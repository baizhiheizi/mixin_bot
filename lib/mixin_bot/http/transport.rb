# frozen_string_literal: true

require 'json'
require 'net/http'
require 'openssl'
require 'uri'
require_relative 'response'

module MixinBot
  module HTTP
    # Stdlib Net::HTTP transport replacing Faraday across core, Computer, and MVM.
    class Transport
      IDEMPOTENT_METHODS = %i[get put head options delete].freeze
      REDACTED_HEADERS = %w[authorization proxy-authorization].freeze

      DEFAULT_RETRY_OPTIONS = {
        max: 2,
        interval: 0.5,
        randomness: 0.5,
        backoff_factor: 2,
        methods: IDEMPOTENT_METHODS
      }.freeze

      TIMEOUT_ERRORS = [
        Net::OpenTimeout,
        Net::ReadTimeout,
        Net::WriteTimeout,
        Errno::ETIMEDOUT
      ].freeze

      CONNECTION_ERRORS = [
        Errno::ECONNRESET,
        Errno::ECONNREFUSED,
        SocketError,
        EOFError,
        OpenSSL::SSL::SSLError
      ].freeze

      attr_reader :url, :proxy, :timeout, :debug, :headers, :retry_options, :raise_error

      def initialize(url:, proxy: nil, timeout: nil, headers: {}, debug: false, # rubocop:disable Metrics/ParameterLists
                     json_decoder: JSONDecoder.method(:parse), raise_error: false,
                     retry_options: DEFAULT_RETRY_OPTIONS, logger: nil)
        @url = url.to_s
        @base_uri = URI.parse(@url)
        @proxy = MixinBot::Proxy.parse(proxy)
        @timeout = timeout
        @headers = (headers || {}).transform_keys(&:to_s)
        @debug = debug ? true : false
        @json_decoder = json_decoder
        @raise_error = raise_error ? true : false
        @retry_options =
          if retry_options == false
            { max: 0, interval: 0, randomness: 0, backoff_factor: 1, methods: [] }
          else
            DEFAULT_RETRY_OPTIONS.merge(retry_options || {})
          end
        @logger = logger
      end

      def get(path, query: nil, headers: {})
        perform(:get, resolve_uri(path, query:), headers:)
      end

      def post(path, body = nil, headers: {})
        perform(:post, resolve_uri(path), body:, headers:)
      end

      def put(path, body = nil, headers: {})
        perform(:put, resolve_uri(path), body:, headers:)
      end

      # Builds a configured Net::HTTP instance (without starting it) for a target URI.
      def build_http(uri = @base_uri)
        http =
          if proxy
            Net::HTTP.new(uri.host, uri.port, proxy.hostname, proxy.port, proxy.user, proxy.password, nil, proxy.https?)
          else
            Net::HTTP.new(uri.host, uri.port)
          end
        http.use_ssl = (uri.scheme == 'https')
        if timeout
          http.open_timeout = timeout
          http.read_timeout = timeout
          http.write_timeout = timeout
        end
        http
      end

      private

      def resolve_uri(path, query: nil)
        target = path.to_s
        uri =
          if target.start_with?('http://', 'https://')
            URI.parse(target)
          else
            URI.join(@base_uri, target.start_with?('/') ? target : "/#{target}")
          end

        if query && !query.empty?
          encoded = URI.encode_www_form(query.compact.sort_by { |k, _| k.to_s })
          uri.query = uri.query && !uri.query.empty? ? "#{uri.query}&#{encoded}" : encoded
        end
        uri
      end

      def perform(verb, uri, body: nil, headers: {})
        max_retries = retry_options[:max].to_i
        attempt = 0
        start_pos = capture_stream_pos(body)
        can_retry = retryable_request?(verb, body, start_pos)

        begin
          request = build_request(verb, uri, body:, headers:)
          log_request(verb, uri, request)
          raw_response = execute_request(uri, request)
          response = build_response(raw_response)
          log_response(response)
          raise MixinBot::HttpError, "HTTP #{response.status}: #{response.raw_body}" if raise_error && !response.success?

          response
        rescue *TIMEOUT_ERRORS => e
          raise MixinBot::TimeoutError, e.message unless can_retry && attempt < max_retries && rewind_body(body, start_pos)

          sleep_before_retry(attempt)
          attempt += 1
          retry
        rescue *CONNECTION_ERRORS => e
          raise MixinBot::ConnectionError, e.message unless can_retry && attempt < max_retries && rewind_body(body, start_pos)

          sleep_before_retry(attempt)
          attempt += 1
          retry
        end
      end

      def capture_stream_pos(body)
        return nil unless body.respond_to?(:read) && body.respond_to?(:pos)

        body.pos
      rescue IOError, Errno::ESPIPE
        nil
      end

      def retryable_request?(verb, body, start_pos)
        methods = Array(retry_options[:methods]).map { |method| method.to_s.downcase.to_sym }
        return false unless methods.include?(verb)
        return true unless body.respond_to?(:read)

        !start_pos.nil? && (body.respond_to?(:seek) || body.respond_to?(:rewind))
      end

      def build_request(verb, uri, body:, headers:)
        klass =
          case verb
          when :get then Net::HTTP::Get
          when :post then Net::HTTP::Post
          when :put then Net::HTTP::Put
          else raise ::ArgumentError, "unsupported HTTP verb: #{verb}"
          end

        request = klass.new(uri)
        @headers.each { |key, value| request[key] = value }
        (headers || {}).each { |key, value| request[key.to_s] = value unless value.nil? }
        assign_body(request, body) unless verb == :get || body.nil?
        request
      end

      def assign_body(request, body)
        if body.respond_to?(:read)
          request.body_stream = body
          length = stream_length(body)
          request['Content-Length'] = length.to_s if length && !request['Content-Length']
        elsif body.is_a?(Hash) || body.is_a?(Array)
          encoded = JSON.generate(body)
          request.body = encoded
          request['Content-Type'] = 'application/json' unless request['Content-Type']
          request['Content-Length'] = encoded.bytesize.to_s unless request['Content-Length']
        else
          payload = body.to_s
          request.body = payload
          request['Content-Length'] = payload.bytesize.to_s unless request['Content-Length']
        end
      end

      def stream_length(stream)
        total =
          if stream.respond_to?(:size)
            stream.size
          elsif stream.respond_to?(:stat)
            stream.stat.size
          elsif stream.respond_to?(:length)
            stream.length
          end
        return nil unless total

        pos = capture_stream_pos(stream)
        pos ? [total - pos, 0].max : total
      end

      def rewind_body(body, start_pos = nil)
        return true unless body.respond_to?(:read)

        if start_pos && body.respond_to?(:seek)
          body.seek(start_pos)
          true
        elsif body.respond_to?(:rewind)
          body.rewind
          true
        else
          false
        end
      rescue IOError, Errno::ESPIPE
        false
      end

      def execute_request(uri, request)
        http = build_http(uri)
        http.start { |conn| conn.request(request) }
      end

      def build_response(raw_response)
        headers = Response::Headers.from(raw_response.to_hash)
        raw_body = raw_response.body
        parsed_body = decode_body(raw_body, headers['content-type'])
        Response.new(status: raw_response.code.to_i, headers:, body: parsed_body, raw_body:)
      end

      def decode_body(raw_body, content_type)
        return raw_body unless @json_decoder && raw_body.is_a?(String) && !raw_body.empty?
        return raw_body unless content_type&.match?(/\bjson\b/i)

        @json_decoder.call(raw_body)
      rescue JSON::ParserError
        raw_body
      end

      def sleep_before_retry(attempt)
        base = retry_options[:interval].to_f * (retry_options[:backoff_factor].to_f**attempt)
        return unless base.positive?

        randomness = retry_options[:randomness].to_f
        jitter = randomness.positive? ? (1.0 + (randomness * (rand - 0.5))) : 1.0
        delay = base * jitter
        sleep(delay) if delay.positive?
      end

      def log_request(verb, uri, request)
        return unless @logger || @debug

        log_debug("request: #{verb.to_s.upcase} #{uri}")
        request.each_header do |key, value|
          logged = REDACTED_HEADERS.include?(key.downcase) ? '[REDACTED]' : value.inspect
          log_debug("request: #{key}: #{logged}")
        end
      end

      def log_response(response)
        return unless @logger || @debug

        log_debug("response: Status #{response.status}")
        response.headers.each { |key, value| log_debug("response: #{key}: #{value.inspect}") }
      end

      def log_debug(message)
        if @logger.respond_to?(:info)
          @logger.info(message)
        elsif @logger.respond_to?(:call)
          @logger.call(message)
        else
          Kernel.warn("[mixin_bot] #{message}")
        end
      end
    end
  end
end

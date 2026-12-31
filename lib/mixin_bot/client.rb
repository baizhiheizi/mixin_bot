# frozen_string_literal: true

require_relative 'client/error_mapper'
require_relative 'json_decoder'

module MixinBot
  ##
  # HTTP client for making requests to the Mixin Network API.
  #
  class Client
    SERVER_SCHEME = 'https'

    attr_reader :config

    def initialize(config)
      @config = config || MixinBot.config
      @conn_mutex = Mutex.new
      rebuild_connection!
    end

    def conn
      key = connection_key
      return @conn if @conn && @conn_key == key

      @conn_mutex.synchronize do
        key = connection_key
        rebuild_connection!(key) if @conn.nil? || @conn_key != key
        @conn
      end
    end

    ##
    # GET request. Remaining keyword arguments are treated as query-string parameters.
    #
    # @return [MixinBot::Models::ApiEnvelope]
    #
    def get(path, **kwargs)
      access_token = kwargs.delete(:access_token)
      exp_in = kwargs.delete(:exp_in) || 300
      scp = kwargs.delete(:scp) || 'FULL'

      fetch_get(path, query: kwargs, access_token:, exp_in:, scp:)
    end

    ##
    # POST with a Hash body (+**kwargs+ merged into JSON object) or an Array body (+*args+).
    #
    # @return [MixinBot::Models::ApiEnvelope]
    #
    def post(path, *args, **kwargs)
      access_token = kwargs.delete(:access_token)
      exp_in = kwargs.delete(:exp_in) || 300
      scp = kwargs.delete(:scp) || 'FULL'

      if Support.present?(args)
        fetch_post_array(path, args, access_token:, exp_in:, scp:)
      else
        fetch_post(path, body: kwargs, access_token:, exp_in:, scp:)
      end
    end

    ##
    # Explicit query-string GET (preferred for new code).
    #
    def fetch_get(path, query: nil, access_token: nil, exp_in: 300, scp: 'FULL', request_id: nil)
      q = (query || {}).dup
      q.compact!
      body = ''
      full_path = q.empty? ? path : "#{path}?#{URI.encode_www_form(q.sort_by { |k, _| k.to_s })}"
      headers = request_headers('GET', full_path, body, access_token:, exp_in:, scp:, request_id:)
      response = conn.get(full_path, headers:)
      parse_response!(verb: 'GET', path: full_path, body:, response:)
    end

    ##
    # Explicit JSON-object POST (preferred for new code).
    #
    def fetch_post(path, body:, access_token: nil, exp_in: 300, scp: 'FULL', request_id: nil)
      payload = body.is_a?(String) ? body : body.compact.to_json
      headers = request_headers('POST', path, payload, access_token:, exp_in:, scp:, request_id:)
      response = conn.post(path, payload, headers:)
      parse_response!(verb: 'POST', path:, body: payload, response:)
    end

    ##
    # Explicit JSON-array POST (e.g. +/users/fetch+, +/safe/keys+).
    #
    def fetch_post_array(path, array_body, access_token: nil, exp_in: 300, scp: 'FULL', request_id: nil)
      payload = array_body.to_json
      headers = request_headers('POST', path, payload, access_token:, exp_in:, scp:, request_id:)
      response = conn.post(path, payload, headers:)
      parse_response!(verb: 'POST', path:, body: payload, response:)
    end

    private

    def connection_key
      [@config.api_host, @config.http_timeout, @config.debug, @config.proxy_config]
    end

    def rebuild_connection!(key = connection_key)
      @conn = HTTP::Transport.new(
        url: "#{SERVER_SCHEME}://#{@config.api_host}",
        proxy: @config.proxy_config,
        timeout: @config.http_timeout,
        debug: @config.debug,
        headers: {
          'Content-Type' => 'application/json',
          'User-Agent' => "mixin_bot/#{MixinBot::VERSION}"
        },
        json_decoder: JSONDecoder.method(:parse)
      )
      @conn_key = key
    end

    def request_headers(method, uri, body, access_token:, exp_in:, scp:, request_id:)
      provided_token = Support.presence(access_token)
      resolved_request_id = Support.presence(request_id)

      if provided_token
        resolved_request_id ||= extract_jwt_jti(provided_token) || SecureRandom.uuid
        token = provided_token
      else
        resolved_request_id ||= SecureRandom.uuid
        token = sign_token(method, uri, body, exp_in:, scp:, request_id: resolved_request_id)
      end

      { 'X-Request-Id' => resolved_request_id }.merge(authorization_headers(token))
    end

    def authorization_headers(token)
      return {} if Support.blank?(token)

      { 'Authorization' => format('Bearer %<access_token>s', access_token: token) }
    end

    def sign_token(method, uri, body, exp_in:, scp:, request_id: nil)
      MixinBot.utils.access_token(
        method,
        uri,
        body,
        exp_in:,
        scp:,
        request_id:,
        app_id: config.app_id,
        session_id: config.session_id,
        private_key: config.session_private_key
      )
    end

    def extract_jwt_jti(token)
      segments = token.to_s.split('.')
      return nil unless segments.size == 3

      payload = JSON.parse(Support::Base64.urlsafe_decode64(segments[1]))
      Support.presence(payload['jti']) if payload.is_a?(Hash)
    rescue ::ArgumentError, JSON::ParserError
      nil
    end

    def parse_response!(verb:, path:, body:, response:)
      result = response.body
      result = {} unless result.is_a?(Hash)

      if Support.blank?(result['error'])
        raise_http_status_error!(verb:, path:, body:, response:) if http_error_status?(response.status)
        return MixinBot::Models::ApiEnvelope.new(result)
      end

      ErrorMapper.raise_for!(verb:, path:, body:, response:, result:)
    end

    def http_error_status?(status)
      [401, 403, 429].include?(status) || status >= 500
    end

    def raise_http_status_error!(verb:, path:, body:, response:)
      klass =
        case response.status
        when 429 then RateLimitError
        when 401 then UnauthorizedError
        when 403 then ForbiddenError
        else ServerError
        end

      raise ErrorMapper.build(klass, verb:, path:, body:, response:, result: {})
    end
  end
end

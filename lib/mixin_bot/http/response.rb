# frozen_string_literal: true

module MixinBot
  module HTTP
    # Lightweight HTTP response returned by {MixinBot::HTTP::Transport}.
    class Response
      # Case-insensitive header map normalized to lowercase keys internally.
      class Headers < Hash
        def self.from(raw_headers)
          result = new
          return result unless raw_headers

          raw_headers.each do |key, value|
            normalized = value.is_a?(Array) ? value.join(', ') : value.to_s
            result[key] = normalized
          end
          result
        end

        def [](key)
          super(key.to_s.downcase)
        end

        def []=(key, value)
          super(key.to_s.downcase, value)
        end
        alias store []=

        def key?(key)
          super(key.to_s.downcase)
        end
        alias include? key?
        alias has_key? key?

        def fetch(key, *, &)
          super(key.to_s.downcase, *, &)
        end
      end

      attr_reader :status, :headers, :body, :raw_body

      def initialize(status:, headers: {}, body: nil, raw_body: nil)
        @status = status.to_i
        @headers = headers.is_a?(Headers) ? headers : Headers.from(headers)
        @body = body
        @raw_body = raw_body
      end

      def success?
        status.between?(200, 299)
      end
    end
  end
end

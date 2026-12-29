# frozen_string_literal: true

require_relative 'proxy'

module MixinBot
  ##
  # Configuration class for storing Mixin bot credentials and settings.
  #
  # This class handles the configuration of bot credentials including:
  # - Application ID and secret
  # - Session ID and private key
  # - Server public key
  # - Spend key and PIN
  # - API, Blaze host, and HTTP/HTTPS proxy settings
  #
  # == Usage
  #
  # Configure globally:
  #
  #   MixinBot.configure do
  #     self.app_id = 'your-app-id'
  #     self.session_id = 'your-session-id'
  #     self.session_private_key = 'your-private-key'
  #     self.server_public_key = 'server-public-key'
  #     self.spend_key = 'your-spend-key'
  #   end
  #
  # The block runs against the configuration instance, so assign with
  # +self.+: a bare +app_id = '...'+ only creates a local variable.
  #
  # Or create a specific configuration instance:
  #
  #   config = MixinBot::Configuration.new(
  #     app_id: 'your-app-id',
  #     session_id: 'your-session-id',
  #     session_private_key: 'your-private-key',
  #     server_public_key: 'server-public-key'
  #   )
  #
  # == Key Conversion
  #
  # The configuration automatically handles key format conversions:
  # - Ed25519 keys are converted from seed format (32 bytes) to full format (64 bytes)
  # - Keys are converted to Curve25519 format when needed
  # - Keys can be provided in various encodings (Base64, hex, etc.)
  #
  class Configuration
    ##
    # List of configurable attributes.
    CONFIGURABLE_ATTRS = %i[
      app_id
      client_secret
      session_id
      session_private_key
      server_public_key
      spend_key
      pin
      api_host
      blaze_host
      proxy
      http_timeout
      session_private_key_curve25519
      server_public_key_curve25519
      debug
    ].freeze
    attr_accessor(*CONFIGURABLE_ATTRS)

    # Acknowledgement policies for the Blaze message loop:
    # - +:on_receipt+ (default): ack immediately on receipt, before the handler
    #   runs (at-most-once dispatch).
    # - +:after_handler+: ack only after the handler completes without raising
    #   (at-least-once dispatch; unacked messages are redelivered on reconnect).
    BLAZE_ACK_POLICIES = %i[on_receipt after_handler].freeze

    DEFAULT_BLAZE_ACK_POLICY = :on_receipt

    attr_reader :blaze_handler, :blaze_ack_policy, :proxy_config

    ##
    # Initializes a new Configuration instance.
    #
    # @param kwargs [Hash] configuration options
    # @option kwargs [String] :app_id the application ID (or :client_id)
    # @option kwargs [String] :client_secret the client secret
    # @option kwargs [String] :session_id the session ID
    # @option kwargs [String] :session_private_key the session private key (or :private_key)
    # @option kwargs [String] :server_public_key the server public key (or :pin_token)
    # @option kwargs [String] :spend_key the spend private key
    # @option kwargs [String] :pin the PIN (defaults to spend_key if not provided)
    # @option kwargs [String] :api_host ('api.mixin.one') the API host
    # @option kwargs [String] :blaze_host ('blaze.mixin.one') the Blaze WebSocket host
    # @option kwargs [String, URI, Hash, MixinBot::Proxy, nil] :proxy HTTP/HTTPS proxy URL or options hash
    # @option kwargs [Numeric] :http_timeout (nil) request timeout in seconds; nil keeps Net::HTTP's default
    # @option kwargs [Boolean] :debug (false) enable debug logging
    #
    # @example
    #   config = MixinBot::Configuration.new(
    #     app_id: '25696f85-b7b4-4509-8c3f-2684a8fc4a2a',
    #     session_id: '25696f85-b7b4-4509-8c3f-2684a8fc4a2a',
    #     session_private_key: 'base64_encoded_key',
    #     server_public_key: 'base64_encoded_key'
    #   )
    #
    def initialize(**kwargs)
      @app_id = kwargs[:app_id] || kwargs[:client_id]
      @client_secret = kwargs[:client_secret]
      @session_id = kwargs[:session_id]
      @api_host = kwargs[:api_host] || 'api.mixin.one'
      @blaze_host = kwargs[:blaze_host] || 'blaze.mixin.one'
      @http_timeout = kwargs[:http_timeout]
      if @http_timeout && (@http_timeout.is_a?(Numeric) ? @http_timeout <= 0 : true)
        raise ArgumentError, "http_timeout must be a positive number of seconds, got #{@http_timeout.inspect}"
      end

      @debug = kwargs[:debug] || false

      @blaze_ack_policy = DEFAULT_BLAZE_ACK_POLICY
      self.blaze_handler = kwargs[:blaze_handler]
      self.blaze_ack_policy = kwargs[:blaze_ack_policy]
      self.proxy = kwargs[:proxy]

      self.session_private_key = kwargs[:session_private_key] || kwargs[:private_key]
      self.server_public_key = kwargs[:server_public_key] || kwargs[:pin_token]
      self.spend_key = kwargs[:spend_key]
      self.pin = kwargs[:pin] || spend_key
    end

    ##
    # Validates if the configuration has all required credentials.
    #
    # Required fields are:
    # - app_id
    # - session_id
    # - session_private_key
    # - server_public_key
    #
    # @return [Boolean] true if all required fields are present
    #
    def valid?
      %i[app_id session_id session_private_key server_public_key].all? do |attr|
        Support.present?(send(attr))
      end
    end

    ##
    # Sets the session private key with automatic format conversion.
    #
    # Handles Ed25519 key conversion:
    # - If key is 32 bytes (seed), converts to 64-byte keypair
    # - Automatically converts to Curve25519 format for encryption
    #
    # @param key [String] the session private key in various formats
    #
    def session_private_key=(key)
      return if Support.blank?(key)

      _private_key = decode_key key
      @session_private_key =
        if _private_key.size == 32
          MixinBot.utils.ed25519_keypair(_private_key).last
        else
          _private_key
        end

      @session_private_key_curve25519 = MixinBot.utils.ed25519_sk_to_curve25519(@session_private_key) if @session_private_key.size == 64
    end

    ##
    # Sets the server public key with automatic format conversion.
    #
    # Converts Ed25519 public key to Curve25519 format when needed.
    # Handles both hex-encoded and Base64-encoded keys.
    #
    # @param key [String] the server public key
    #
    def server_public_key=(key)
      return if Support.blank?(key)

      @server_public_key = decode_key key
      # HEX encoded — sniff the whitespace-stripped copy so the classification
      # matches +decode_key+, which accepts hex keys with stray spaces or
      # wrapped lines; a raw sniff would skip the Curve25519 conversion.
      @server_public_key_curve25519 =
        if key.gsub(/\s+/, '').match?(/\A\h{32,}\z/i)
          MixinBot.utils.ed25519_pk_to_curve25519 @server_public_key
        else
          server_public_key
        end
    end

    ##
    # Sets the spend key with automatic format conversion.
    #
    # Used for signing transactions in the Safe API.
    # Converts from seed format to full keypair if needed.
    #
    # @param key [String] the spend private key
    #
    def spend_key=(key)
      return if Support.blank?(key)

      _private_key = decode_key key
      @spend_key =
        if _private_key.size == 32
          MixinBot.utils.ed25519_keypair(_private_key).last
        else
          _private_key
        end
    end

    ##
    # Sets the PIN with automatic format conversion.
    #
    # The PIN is used for certain operations requiring additional authorization.
    # Defaults to the spend_key if not explicitly set.
    #
    # @param key [String] the PIN key
    #
    def pin=(key)
      return if Support.blank?(key)

      _private_key = decode_key key
      @pin =
        if _private_key.size == 32
          MixinBot.utils.ed25519_keypair(_private_key).last
        else
          _private_key
        end
    end

    ##
    # Sets the callable invoked for each decoded Blaze message envelope.
    #
    # Used by MixinBot::Blaze::Reactor (and the +plugin :mixin_blaze+ Puma
    # plugin) to dispatch messages. The callable receives the full decoded
    # message envelope Hash (with +action+ and +data+ keys).
    #
    # @param callable [#call, nil] the message handler; must respond to #call
    # @raise [ArgumentError] if a non-callable, non-nil value is given
    #
    def blaze_handler=(callable)
      unless callable.nil? || callable.respond_to?(:call)
        raise ArgumentError,
              "blaze_handler must respond to #call, got #{callable.inspect}"
      end

      @blaze_handler = callable
    end

    ##
    # Sets the Blaze acknowledgement policy.
    #
    # @param policy [Symbol] +:on_receipt+ (default) or +:after_handler+
    # @raise [ArgumentError] for unknown policies
    #
    def blaze_ack_policy=(policy)
      return if policy.nil?

      policy = policy.to_sym
      unless BLAZE_ACK_POLICIES.include?(policy)
        raise ArgumentError,
              "blaze_ack_policy must be one of #{BLAZE_ACK_POLICIES.join(', ')}, got #{policy.inspect}"
      end

      @blaze_ack_policy = policy
    end

    ##
    # Sets the HTTP/HTTPS proxy used by REST, attachment upload, Blaze WebSocket,
    # Computer, and MVM clients.
    #
    # @param value [String, URI, Hash, MixinBot::Proxy, nil]
    # @raise [MixinBot::ArgumentError] when the proxy format or scheme is invalid
    #
    def proxy=(value)
      parsed = MixinBot::Proxy.parse(value)
      if parsed.nil?
        @proxy_config = nil
        @proxy = nil
      else
        @proxy_config = parsed
        @proxy = normalize_stored_proxy(value, parsed)
      end
    end

    private

    def normalize_stored_proxy(value, parsed)
      case value
      when String
        value.strip.freeze
      when URI
        value.dup.freeze
      when Hash
        value.transform_values do |v|
          v.is_a?(String) || v.is_a?(URI) ? v.dup.freeze : v
        end.freeze
      else
        parsed.origin.freeze
      end
    end

    def decode_key(key)
      MixinBot.utils.decode_key key
    end
  end
end

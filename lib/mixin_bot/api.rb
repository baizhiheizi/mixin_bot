# frozen_string_literal: true

require_relative 'client'
require_relative 'configuration'
require_relative 'api/address'
require_relative 'api/app'
require_relative 'api/asset'
require_relative 'api/attachment'
require_relative 'api/auth'
require_relative 'api/blaze'
require_relative 'api/chain'
require_relative 'api/code'
require_relative 'api/circle'
require_relative 'api/computer_api'
require_relative 'api/conversation'
require_relative 'api/deposit'
require_relative 'api/encrypted_message'
require_relative 'api/external'
require_relative 'api/fiat'
require_relative 'api/inscription'
require_relative 'api/legacy_collectible'
require_relative 'api/legacy_user'
require_relative 'api/legacy_multisig'
require_relative 'api/legacy_output'
require_relative 'api/legacy_payment'
require_relative 'api/legacy_snapshot'
require_relative 'api/legacy_transaction'
require_relative 'api/legacy_transfer'
require_relative 'api/me'
require_relative 'api/message'
require_relative 'api/multisig'
require_relative 'api/network'
require_relative 'api/network_asset'
require_relative 'api/output'
require_relative 'api/payment'
require_relative 'api/pin_payload'
require_relative 'api/pin'
require_relative 'api/rpc'
require_relative 'api/session'
require_relative 'api/snapshot'
require_relative 'api/tip'
require_relative 'api/transaction'
require_relative 'api/transfer'
require_relative 'api/turn'
require_relative 'api/user'
require_relative 'api/withdraw'

module MixinBot
  ##
  # Main API interface for interacting with Mixin Network.
  #
  # The API class provides access to all Mixin Network endpoints including:
  # - User and bot profile management
  # - Asset management (read assets, check balances)
  # - Transfers and payments (Safe API and legacy)
  # - Messaging (send/receive messages via Blaze)
  # - Conversations and encrypted messages
  # - Multisig operations
  # - NFT and collectible operations
  # - Transaction building and signing
  # - Withdrawal operations
  #
  # == Usage
  #
  # === Using Global Configuration
  #
  #   MixinBot.configure do
  #     self.app_id = 'your-app-id'
  #     self.session_id = 'your-session-id'
  #     self.session_private_key = 'your-private-key'
  #     self.server_public_key = 'server-public-key'
  #   end
  #
  #   # Access via global instance
  #   MixinBot.api.me
  #   MixinBot.api.assets
  #
  # === Creating Dedicated Instances
  #
  #   api = MixinBot::API.new(
  #     app_id: 'your-app-id',
  #     session_id: 'your-session-id',
  #     session_private_key: 'your-private-key',
  #     server_public_key: 'server-public-key'
  #   )
  #
  #   api.me
  #   api.assets
  #
  # == API Categories
  #
  # === Profile & Users
  # - me, safe_me, update_me - Bot profile operations
  # - user, fetch_users, search_user, create_user - User lookup and creation
  # - friends - List bot friends
  #
  # === Assets & Balance
  # - assets, asset - Read asset information
  # - ticker - Get asset ticker data
  # - fetch_assets, asset_balance - Safe asset lookups and balances
  #
  # === Transfers & Payments
  # - create_transfer, create_safe_transfer - Send payments
  # - create_safe_multisig_transfer - Spend multi-member Safe UTXOs through the multisig API
  # - build_safe_transaction - Build raw transactions
  # - sign_safe_transaction - Sign transactions
  # - send_safe_transaction - Submit signed transactions
  #
  # === Messaging
  # - blaze - Connect to Blaze WebSocket
  # - send_message - Send text/data messages
  # - post_encrypted_messages - Send encrypted messages
  #
  # === UTXOs & Multisig
  # - safe_outputs - Read unspent outputs
  # - create_safe_multisig_request - Multisig requests
  # - create_safe_keys - Generate ghost keys
  #
  # === Inscriptions
  # - collection, collectible - Read collections and items
  #
  # == Examples
  #
  # Get bot information:
  #
  #   profile = MixinBot.api.me
  #   puts profile['full_name']
  #
  # Read assets:
  #
  #   assets = MixinBot.api.assets['data']
  #   assets.each do |asset|
  #     puts "#{asset['symbol']}: #{asset['balance']}"
  #   end
  #
  # Send a transfer:
  #
  #   result = MixinBot.api.create_transfer(
  #     members: ['recipient-user-id'],
  #     threshold: 1,
  #     asset_id: 'asset-uuid',
  #     amount: '0.01',
  #     memo: 'Payment for services',
  #     trace_id: SecureRandom.uuid
  #   )
  #
  class API
    ##
    # @return [MixinBot::Configuration] the configuration for this API instance
    attr_reader :config

    ##
    # @return [MixinBot::Client] the HTTP client for making API requests
    attr_reader :client

    ##
    # Initializes a new API instance.
    #
    # If no parameters are provided, uses the global MixinBot configuration.
    # Otherwise, creates a new configuration with the provided parameters.
    #
    # @param kwargs [Hash] configuration options (see Configuration#initialize)
    # @option kwargs [String] :app_id the application ID
    # @option kwargs [String] :session_id the session ID
    # @option kwargs [String] :session_private_key the session private key
    # @option kwargs [String] :server_public_key the server public key
    # @option kwargs [String] :spend_key the spend private key (for Safe API)
    # @option kwargs [String, URI, Hash] :proxy HTTP/HTTPS proxy URL or options hash
    #
    # @example Using global configuration
    #   api = MixinBot::API.new
    #
    # @example With custom configuration
    #   api = MixinBot::API.new(
    #     app_id: 'your-app-id',
    #     session_id: 'your-session-id',
    #     session_private_key: 'your-private-key',
    #     server_public_key: 'server-public-key'
    #   )
    #
    def initialize(**kwargs)
      @config =
        if Support.present?(kwargs)
          MixinBot::Configuration.new(**kwargs)
        else
          MixinBot.config
        end

      @client = Client.new(@config)
    end

    ##
    # Provides access to utility methods.
    #
    # @return [Module] the Utils module
    #
    def utils
      MixinBot::Utils
    end

    ##
    # Returns the client ID (same as app_id).
    #
    # @return [String] the client ID
    #
    def client_id
      config.app_id
    end

    ##
    # Generates an access token for API authentication.
    #
    # Creates a JWT token signed with the bot's private key for authenticating
    # API requests. The token includes request details and has a limited lifetime.
    #
    # @param method [String] the HTTP method (GET, POST, etc.)
    # @param uri [String] the request URI path
    # @param body [String] the request body
    # @param kwargs [Hash] additional options
    # @option kwargs [Integer] :exp_in (300) token expiration time in seconds
    # @option kwargs [String] :scp ('FULL') token scope
    #
    # @return [String] the JWT access token
    #
    # @example
    #   token = api.access_token('GET', '/me', '')
    #
    def access_token(method, uri, body = '', **kwargs)
      utils.access_token(
        method,
        uri,
        body,
        exp_in: kwargs.delete(:exp_in) || 300,
        scp: kwargs.delete(:scp) || 'FULL',
        app_id: config.app_id,
        session_id: config.session_id,
        private_key: config.session_private_key,
        request_id: kwargs.delete(:request_id)
      )
    end
    alias sign_authentication_token access_token
    alias sign_authentication_token_without_body access_token

    def sign_authentication_token_with_request_id(method, uri, body, request_id = nil, **kwargs)
      request_id ||= kwargs.delete(:request_id)
      access_token(method, uri, body, request_id:, **kwargs)
    end

    ##
    # Encodes a transaction hash to raw transaction format.
    #
    # @param txn [Hash] the transaction hash with keys: version, asset, inputs, outputs, extra
    # @return [String] the hex-encoded raw transaction
    #
    # @example
    #   raw = api.encode_raw_transaction(
    #     version: 5,
    #     asset: 'asset-id',
    #     inputs: [...],
    #     outputs: [...],
    #     extra: 'memo'
    #   )
    #
    def encode_raw_transaction(txn)
      utils.encode_raw_transaction txn
    end

    ##
    # Decodes a raw transaction to a hash.
    #
    # @param raw [String] the hex-encoded raw transaction
    # @return [Hash] the decoded transaction
    #
    # @example
    #   txn = api.decode_raw_transaction(raw_hex)
    #   puts txn['asset']
    #   puts txn['inputs']
    #
    def decode_raw_transaction(raw)
      utils.decode_raw_transaction raw
    end

    ##
    # Generates a trace ID from a transaction hash.
    #
    # Creates a deterministic UUID trace ID from a transaction hash,
    # useful for tracking outputs from a transaction.
    #
    # @param hash [String] the transaction hash
    # @param output_index [Integer] the output index (default: 0)
    # @return [String] the generated trace UUID
    #
    # @example
    #   trace_id = api.generate_trace_from_hash(tx_hash, 0)
    #
    def generate_trace_from_hash(hash, output_index = 0)
      utils.generate_trace_from_hash hash, output_index
    end

    ##
    # Encodes a raw transaction using native mixin command-line tool.
    #
    # Requires the 'mixin' command to be installed and available in PATH.
    # This is an alternative to the Ruby implementation.
    #
    # @param json [String] the transaction JSON
    # @return [String] the encoded raw transaction
    # @raise [MixinBot::ArgumentError] if json is not a valid JSON String
    # @raise [RuntimeError] if mixin command is not available or fails
    #
    def encode_raw_transaction_native(json)
      ensure_mixin_command_exist
      raise MixinBot::ArgumentError, 'json must be a JSON String' unless json.is_a?(String)

      JSON.parse(json)

      output, error, status = Open3.capture3('mixin', 'signrawtransaction', '--raw', json)
      raise error unless error.empty?
      raise "mixin signrawtransaction failed (status #{status.exitstatus})" unless status.success?

      output.chomp
    rescue JSON::ParserError => e
      raise MixinBot::ArgumentError, "invalid transaction JSON: #{e.message}"
    end

    ##
    # Decodes a raw transaction using native mixin command-line tool.
    #
    # Requires the 'mixin' command to be installed and available in PATH.
    # This is an alternative to the Ruby implementation.
    #
    # @param raw [String] the hex-encoded raw transaction
    # @return [Hash] the decoded transaction
    # @raise [MixinBot::ArgumentError] if raw is not valid even-length hex
    # @raise [RuntimeError] if mixin command is not available or fails
    #
    def decode_raw_transaction_native(raw)
      ensure_mixin_command_exist
      unless raw.is_a?(String) && !raw.empty? && raw.bytesize.even? && raw.match?(/\A\h+\z/)
        raise MixinBot::ArgumentError, 'invalid transaction hex'
      end

      output, error, status = Open3.capture3('mixin', 'decoderawtransaction', '--raw', raw)
      raise error unless error.empty?
      raise "mixin decoderawtransaction failed (status #{status.exitstatus})" unless status.success?

      JSON.parse output.chomp
    end

    include MixinBot::API::Address
    include MixinBot::API::App
    include MixinBot::API::Asset
    include MixinBot::API::Attachment
    include MixinBot::API::Auth
    include MixinBot::API::Blaze
    include MixinBot::API::Chain
    include MixinBot::API::Code
    include MixinBot::API::Circle
    include MixinBot::API::ComputerApi
    include MixinBot::API::Conversation
    include MixinBot::API::Deposit
    include MixinBot::API::EncryptedMessage
    include MixinBot::API::External
    include MixinBot::API::Fiat
    include MixinBot::API::Inscription
    include MixinBot::API::LegacyCollectible
    include MixinBot::API::LegacyUser
    include MixinBot::API::LegacyMultisig
    include MixinBot::API::LegacyOutput
    include MixinBot::API::LegacyPayment
    include MixinBot::API::LegacySnapshot
    include MixinBot::API::LegacyTransaction
    include MixinBot::API::LegacyTransfer
    include MixinBot::API::Me
    include MixinBot::API::Message
    include MixinBot::API::Multisig
    include MixinBot::API::Network
    include MixinBot::API::NetworkAsset
    include MixinBot::API::Output
    include MixinBot::API::Payment
    include MixinBot::API::Pin
    include MixinBot::API::Rpc
    include MixinBot::API::Session
    include MixinBot::API::Snapshot
    include MixinBot::API::Tip
    include MixinBot::API::PinPayload
    include MixinBot::API::Transaction
    include MixinBot::API::Transfer
    include MixinBot::API::Turn
    include MixinBot::API::User
    include MixinBot::API::Withdraw

    private

    def warn_legacy_mixin_api!(api_label)
      MixinBot.deprecator.warn(
        "MixinBot legacy API #{api_label} is deprecated; migrate to the Safe API. See CHANGELOG for 2.0.0."
      )
    end

    def ensure_mixin_command_exist
      return if command?('mixin')

      raise '`mixin` command is not valid!'
    end

    def command?(name)
      _output, _error, status = Open3.capture3('which', name.to_s)
      status.success?
    rescue Errno::ENOENT
      false
    end
  end
end

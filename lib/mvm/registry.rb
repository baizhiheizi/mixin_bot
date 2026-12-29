# frozen_string_literal: true

module MVM
  class Registry
    attr_reader :rpc, :registry

    def initialize(rpc_url: MVM::RPC_URL, registry_address: MVM::REGISTRY_ADDRESS)
      @rpc = Eth::Client.create rpc_url
      @registry = Eth::Contract.from_abi name: 'Registry', address: registry_address,
                                         abi: File.read(File.expand_path('./abis/registry.json', __dir__))
    end

    def pid
      hex = @rpc.call(@registry, 'PID').to_s(16)
      MixinBot::UUID.new(hex:).unpacked
    end

    def version
      @rpc.call @registry, 'VERSION'
    end

    def asset_from_contract(contract)
      hex = @rpc.call(@registry, 'assets', contract).to_s(16)
      MixinBot::UUID.new(hex:).unpacked
    end

    def users_from_contract(contract)
      self.class.decode_users(@rpc.call(@registry, 'users', contract))
    end

    def user_from_contract(contract)
      group = users_from_contract contract
      group[:members].first
    end

    def contract_from_asset(asset_id)
      @rpc.call @registry, 'contracts', asset_id.gsub('-', '').to_i(16)
    end

    def contract_from_user(user_id)
      contract_from_multisig [user_id], 1
    end

    def contract_from_multisig(user_ids, threshold)
      @rpc.call @registry, 'contracts', self.class.multisig_id(user_ids, threshold)
    end

    class << self
      ##
      # Decodes what the Registry's +users+ view returns for a contract: the
      # number of members and the threshold as big-endian uint16s, around the
      # 16-byte member ids.
      #
      # @param payload [String] the ABI-decoded +bytes+ value
      # @return [MixinBot::Support::IndifferentHash] +members+ as unpacked
      #   user ids, and +threshold+
      # @raise [MixinBot::ArgumentError] if the payload ends before every
      #   member, or the threshold after them, is read
      #
      def decode_users(payload)
        cursor = MixinBot::Utils::Cursor.new(payload)
        members = Array.new(cursor.read_uint16) { MixinBot::UUID.new(raw: cursor.read(16)).unpacked }

        MixinBot::Support::IndifferentHash.from(members:, threshold: cursor.read_uint16)
      end

      ##
      # The Registry id of a multisig: keccak256 over the member count, the
      # sorted 16-byte member ids and the threshold, the integers as
      # big-endian uint16s.
      #
      # @param user_ids [Array<String>] member user ids
      # @param threshold [Integer] the multisig threshold
      # @return [Integer] the id as it is passed to the Registry's +contracts+ view
      # @raise [MixinBot::InvalidUuidFormatError] for a user id that is not 32 hex digits
      # @raise [ArgumentError] for a blank user id
      #
      def multisig_id(user_ids, threshold)
        bytes = MixinBot.utils.pack_uint16(user_ids.length)
        user_ids.sort.each do |user_id|
          packed = MixinBot::UUID.new(hex: user_id).packed
          raise ArgumentError, 'invalid user_id: blank' unless packed

          bytes << packed
        end
        bytes << MixinBot.utils.pack_uint16(threshold)

        Eth::Util.keccak256(bytes).unpack1('H*').to_i(16)
      end
    end
  end
end

# frozen_string_literal: true

require 'test_helper'
require 'mvm'

module MVM
  ##
  # Replays test/fixtures/golden/mvm_registry.json, which the Integer-array
  # codec at 38826ca produced, against the Cursor-based one.
  class RegistryCodecTest < Minitest::Test
    FIXTURE = File.expand_path('../fixtures/golden/mvm_registry.json', __dir__)

    # Answers every call with the same value and records the argument.
    class FakeRpc
      attr_reader :arguments

      def initialize(result)
        @result = result
        @arguments = []
      end

      def call(_registry, _name, argument)
        @arguments << argument
        @result
      end
    end

    def setup
      super
      @data = JSON.parse(File.read(FIXTURE))
    end

    def test_users_from_contract
      @data['mvm_users_from_contract'].each do |recorded|
        registry, = registry(unhex(recorded['payload']))

        assert_equal recorded['result'], registry.users_from_contract('0x1'), "payload #{recorded['payload']}"
      end
    end

    def test_contract_from_multisig
      @data['mvm_contract_from_multisig'].each do |recorded|
        registry, rpc = registry('0x0')

        assert_equal recorded['result'], registry.contract_from_multisig(recorded['user_ids'], recorded['threshold'])
        assert_equal recorded['rpc_argument'], "0x#{rpc.arguments.last.to_s(16)}", recorded['user_ids'].join(',')
      end
    end

    def test_multisig_id_does_not_depend_on_member_order
      recorded = @data['mvm_contract_from_multisig'].first

      assert_equal MVM::Registry.multisig_id(recorded['user_ids'], recorded['threshold']),
                   MVM::Registry.multisig_id(recorded['user_ids'].reverse, recorded['threshold'])
    end

    def test_decode_users_rejects_a_truncated_payload
      payload = unhex(@data['mvm_users_from_contract'][1]['payload'])

      [1, 2, 17, 49].each do |cut|
        error = assert_raises(MixinBot::ArgumentError) { MVM::Registry.decode_users(payload.byteslice(0, cut)) }

        assert_match(/not enough bytes/, error.message, "cut at #{cut}")
      end
    end

    def test_multisig_id_rejects_an_invalid_user_id
      assert_raises(MixinBot::InvalidUuidFormatError) { MVM::Registry.multisig_id(['not-a-user-id'], 1) }
      assert_raises(ArgumentError) { MVM::Registry.multisig_id([''], 1) }
    end

    private

    def unhex(string)
      [string].pack('H*')
    end

    def registry(result)
      rpc = FakeRpc.new(result)
      registry = MVM::Registry.allocate
      registry.instance_variable_set(:@rpc, rpc)
      registry.instance_variable_set(:@registry, :registry)
      [registry, rpc]
    end
  end
end

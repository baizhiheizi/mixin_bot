# frozen_string_literal: true

require 'test_helper'

module MVM
  class TestMvm < Minitest::Test
    def test_removed_unused_error_subclasses
      refute MVM.const_defined?(:HttpError, false)
      refute MVM.const_defined?(:ResponseError, false)
    end

    def test_nft_memoizes_only_without_params
      prev = MVM.instance_variable_get(:@nft)
      MVM.instance_variable_set(:@nft, nil)
      calls = []
      fake_new = lambda do |**kwargs|
        obj = Object.new
        calls << [kwargs, obj]
        obj
      end

      with_singleton_methods(MVM::Nft, new: fake_new) do
        default1 = MVM.nft
        default2 = MVM.nft
        custom1 = MVM.nft(rpc_url: 'https://custom-1.example')
        custom2 = MVM.nft(rpc_url: 'https://custom-2.example')
        default3 = MVM.nft

        assert_same default1, default2
        assert_same default1, default3
        refute_same default1, custom1
        refute_same custom1, custom2
        assert_equal [{}, { rpc_url: 'https://custom-1.example' }, { rpc_url: 'https://custom-2.example' }],
                     calls.map(&:first)
      end
    ensure
      MVM.instance_variable_set(:@nft, prev)
    end

    def test_registry_memoizes_only_without_params
      prev = MVM.instance_variable_get(:@registry)
      MVM.instance_variable_set(:@registry, nil)
      calls = []
      fake_new = lambda do |**kwargs|
        obj = Object.new
        calls << [kwargs, obj]
        obj
      end

      with_singleton_methods(MVM::Registry, new: fake_new) do
        default1 = MVM.registry
        default2 = MVM.registry
        custom1 = MVM.registry(rpc_url: 'https://custom-1.example')
        custom2 = MVM.registry(rpc_url: 'https://custom-2.example')
        default3 = MVM.registry

        assert_same default1, default2
        assert_same default1, default3
        refute_same default1, custom1
        refute_same custom1, custom2
        assert_equal [{}, { rpc_url: 'https://custom-1.example' }, { rpc_url: 'https://custom-2.example' }],
                     calls.map(&:first)
      end
    ensure
      MVM.instance_variable_set(:@registry, prev)
    end

    def test_client_guards_logger_sets_timeout_and_uses_json_decoder
      prev_debug = MixinBot.config.debug
      prev_timeout = MixinBot.config.http_timeout

      MixinBot.config.debug = false
      MixinBot.config.http_timeout = 12
      quiet_client = MVM::Client.new('bridge.mvm.dev')
      refute_includes quiet_client.conn.builder.handlers, Faraday::Response::Logger
      assert_equal 12, quiet_client.conn.options.timeout

      json_handler = quiet_client.conn.builder.handlers.find { |h| h == Faraday::Response::Json }
      refute_nil json_handler
      assert_equal({ parser_options: { decoder: [MixinBot::JSONDecoder, :parse] } },
                   json_handler.instance_variable_get(:@kwargs))

      MixinBot.config.debug = true
      MixinBot.config.http_timeout = nil
      debug_client = MVM::Client.new('bridge.mvm.dev')
      assert_includes debug_client.conn.builder.handlers, Faraday::Response::Logger
      assert_nil debug_client.conn.options.timeout
    ensure
      MixinBot.config.debug = prev_debug
      MixinBot.config.http_timeout = prev_timeout
    end

    def test_nft_caches_abi_constants_and_converts_collection_with_to_s
      assert_kind_of String, MVM::Nft::MIRROR_ABI
      assert_predicate MVM::Nft::MIRROR_ABI, :frozen?
      assert_kind_of String, MVM::Nft::ERC721_ABI
      assert_predicate MVM::Nft::ERC721_ABI, :frozen?

      uuid = 'dbef5999-fcb1-4f58-b84f-6b7af9694280'
      collection_int = uuid.delete('-').to_i(16)
      fake_rpc = Object.new
      fake_rpc.define_singleton_method(:call) { |*_args| collection_int }

      nft = MVM::Nft.allocate
      nft.instance_variable_set(:@rpc, fake_rpc)
      nft.instance_variable_set(:@mirror, :mirror)

      assert_equal uuid, nft.collection_from_contract('0xCe773d418eBCBbA0Dc6601806ED8B9741df83C81')
    end

    def test_nft_collection_from_contract_pads_leading_zero_hex
      uuid = '00ef5999-fcb1-4f58-b84f-6b7af9694280'
      collection_int = uuid.delete('-').to_i(16)
      fake_rpc = Object.new
      fake_rpc.define_singleton_method(:call) { |*_args| collection_int }

      nft = MVM::Nft.allocate
      nft.instance_variable_set(:@rpc, fake_rpc)
      nft.instance_variable_set(:@mirror, :mirror)

      assert_equal uuid, nft.collection_from_contract('0xCe773d418eBCBbA0Dc6601806ED8B9741df83C81')
    end

    def test_client_rebuilds_connection_when_debug_or_timeout_changes
      prev_debug = MixinBot.config.debug
      prev_timeout = MixinBot.config.http_timeout

      MixinBot.config.debug = false
      MixinBot.config.http_timeout = 10
      client = MVM::Client.new('bridge.mvm.dev')
      conn1 = client.conn
      assert_same conn1, client.conn

      MixinBot.config.debug = true
      conn2 = client.conn
      refute_same conn1, conn2
      assert_includes conn2.builder.handlers, Faraday::Response::Logger

      MixinBot.config.http_timeout = 25
      conn3 = client.conn
      refute_same conn2, conn3
      assert_equal 25, conn3.options.timeout
      assert_same conn3, client.conn
    ensure
      MixinBot.config.debug = prev_debug
      MixinBot.config.http_timeout = prev_timeout
    end

    def test_registry_decode_users_returns_indifferent_hash
      member = 'eb15555b-fc93-3b2c-a899-5a87d29422ec'
      payload = [1].pack('n') + MixinBot::UUID.new(hex: member).packed + [1].pack('n')
      group = MVM::Registry.decode_users(payload)

      assert_instance_of MixinBot::Support::IndifferentHash, group
      assert_equal [member], group['members']
      assert_equal [member], group[:members]
      assert_equal 1, group['threshold']
      assert_equal 1, group[:threshold]
    end
  end
end

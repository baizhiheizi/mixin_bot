# frozen_string_literal: true

require 'test_helper'
require 'base64'

module MixinBot
  class TestTransaction < Minitest::Test
    include WebMock::API

    def test_build_object_transaction
      extra = 'May the HOPE be with you!'
      tx = MixinBot.api.build_object_transaction extra

      raw = MixinBot.utils.encode_raw_transaction tx

      request_id = SecureRandom.uuid
      request = MixinBot.api.create_safe_transaction_request(request_id, raw)['data']

      assert_equal request.first['request_id'], request_id
    end

    def test_build_inscribe_transaction
      text = 'May the HOPE be with you!'
      content = "text/plain;charset=UTF-8;#{Base64.strict_encode64(text)}"
      collection_hash = 'd448f7d5ffc44f08e8c41f89573039dfbfc7d94d7f40314ac1780186005a0f3f'

      tx = MixinBot.api.build_inscribe_transaction(content:, collection_hash:)
      raw = MixinBot.utils.encode_raw_transaction tx

      request_id = SecureRandom.uuid
      request = MixinBot.api.create_safe_transaction_request(request_id, raw)['data']

      assert_equal request.first['request_id'], request_id
    end

    def test_build_inscribe_transaction_uses_instance_build_object_transaction
      session_kp = MixinBot.utils.ed25519_keypair
      spend_kp = MixinBot.utils.ed25519_keypair
      other_api = MixinBot::API.new(
        app_id: TEST_UID_2,
        session_id: SecureRandom.uuid,
        session_private_key: session_kp[1].unpack1('H*'),
        server_public_key: session_kp[0].unpack1('H*'),
        spend_key: spend_kp[1].unpack1('H*')
      )
      content = "text/plain;charset=UTF-8;#{Base64.strict_encode64('isolated')}"
      collection_hash = 'd448f7d5ffc44f08e8c41f89573039dfbfc7d94d7f40314ac1780186005a0f3f'

      tx = with_singleton_methods(
        MixinBot.api,
        build_object_transaction: ->(*, **) { flunk 'global MixinBot.api.build_object_transaction must not be called' }
      ) do
        other_api.build_inscribe_transaction(content:, collection_hash:)
      end

      extra = JSON.parse(tx[:extra])
      assert_equal MixinBot.utils.build_mix_address(members: [TEST_UID_2], threshold: 1), extra['recipient']
      assert_requested(:get, %r{\Ahttps://api\.mixin\.one/safe/outputs\?}) do |req|
        token = req.headers['Authorization']&.delete_prefix('Bearer ')
        payload = JSON.parse(Base64.urlsafe_decode64(token.split('.')[1]))
        payload['uid'] == TEST_UID_2
      end
    end

    def test_transaction_signer_rejects_missing_or_short_spend_key
      raw = MixinBot::Transaction.new(
        version: 5,
        asset: '11' * 32,
        extra: '',
        references: [],
        inputs: [{ 'hash' => '22' * 32, 'index' => 0 }],
        outputs: [{ 'type' => 0, 'amount' => '1', 'keys' => ['33' * 32], 'mask' => '44' * 32, 'script' => 'fffe01' }]
      ).encode.hex
      empty_config = MixinBot::Configuration.new

      assert_raises(MixinBot::ArgumentError) do
        Safe::TransactionSigner.sign_real(config: empty_config, raw:, utxos: [], request: { 'views' => [] }, spend_key: nil)
      end
      assert_raises(MixinBot::ArgumentError) do
        Safe::TransactionSigner.sign_real(config: empty_config, raw:, utxos: [], request: { 'views' => [] }, spend_key: 'aa' * 16)
      end
    end

    def test_create_object_storage_transaction_does_not_forward_references
      calls = []
      api = MixinBot.api

      with_singleton_methods(api, create_safe_transfer: ->(**kwargs) { calls << kwargs }) do
        api.create_object_storage_transaction(extra: 'hello', trace_id: 'trace-1', references: ['ref-1'])
        api.create_object_storage_transaction(extra: 'hello', trace_id: 'trace-2', _references: ['ref-2'])
      end

      assert_equal 2, calls.size
      calls.each do |kwargs|
        refute_includes kwargs.keys, :references
        refute_includes kwargs.keys, :_references
        assert_equal 'trace', kwargs[:trace_id][0, 5]
      end
    end
  end
end

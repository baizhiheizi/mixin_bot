# frozen_string_literal: true

require 'test_helper'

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
  end
end

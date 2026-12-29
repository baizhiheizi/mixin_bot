# frozen_string_literal: true

require 'test_helper'
require 'jose'

module MixinBot
  class TestPin < Minitest::Test
    def setup; end

    def test_verify_pin
      res = MixinBot.api.verify_pin(PIN_CODE)

      refute_nil res['data']
    end

    # it 'decrypt encrypted pin_code' do
    def test_decrypt_encrypted_pin
      encrypted_pin = MixinBot.api.encrypt_pin(PIN_CODE)
      decrypted_pin = MixinBot.api.decrypt_pin(encrypted_pin)

      assert_equal PIN_CODE, decrypted_pin.byteslice(0, PIN_CODE.bytesize)
    end

    def test_generate_shared_key_with_server_rsa
      rsa = OpenSSL::PKey::RSA.new(2048)
      session_id = SecureRandom.uuid
      expected_key = SecureRandom.random_bytes(32)
      encrypted_token = JOSE::JWA::PKCS1.rsaes_oaep_encrypt('SHA256', expected_key, rsa.public_key, session_id)
      api = MixinBot::API.new(
        app_id: TEST_UID,
        session_id:,
        session_private_key: rsa.to_pem,
        server_public_key: Base64.strict_encode64(encrypted_token)
      )

      assert_equal expected_key, api.generate_shared_key_with_server
    end

    def test_verify_pin_uses_instance_config_pin
      session_kp = MixinBot.utils.ed25519_keypair
      api = MixinBot::API.new(
        app_id: TEST_UID_2,
        session_id: SecureRandom.uuid,
        session_private_key: session_kp[1].unpack1('H*'),
        server_public_key: session_kp[0].unpack1('H*'),
        pin: '654321'
      )
      captured_body = nil
      WebMock.stub_request(:post, 'https://api.mixin.one/pin/verify').to_return do |req|
        captured_body = JSON.parse(req.body)
        {
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: JSON.dump('data' => { 'pin' => 'verified' }, 'error' => nil)
        }
      end

      api.verify_pin

      refute_nil captured_body
      decrypted = api.decrypt_pin(captured_body['pin'])
      assert_equal '654321', decrypted.byteslice(0, 6)
    end
  end
end

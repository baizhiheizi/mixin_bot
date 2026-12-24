# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestDecoderUtils < Minitest::Test
    def test_decode_key_hex
      hex = 'ab' * 32
      assert_equal ['ab' * 32].pack('H*'), MixinBot.utils.decode_key(hex)
    end

    def test_decode_key_base64
      binary = "\xFB\xEF\xBE".b * 5
      key = Base64.urlsafe_encode64(binary)
      assert_equal binary, MixinBot.utils.decode_key(key)
    end

    def test_decode_key_standard_base64
      binary = ("\xFB\xFF\xFE".b * 10) + "\x01\x02".b
      key = Base64.strict_encode64(binary)
      assert_includes key, '+'
      assert_includes key, '/'
      assert_equal binary, MixinBot.utils.decode_key(key)
    end

    def test_decode_key_standard_base64_with_whitespace
      binary = "\xFB\xFF\xFE".b * 5
      key = Base64.strict_encode64(binary).insert(8, "\n")
      assert_includes key, '+'
      assert_includes key, '/'
      assert_equal binary, MixinBot.utils.decode_key(key)
    end

    def test_decode_key_rejects_malformed_base64
      assert_raises(::ArgumentError) { MixinBot.utils.decode_key('a') }
      assert_raises(::ArgumentError) { MixinBot.utils.decode_key('YWJj====') }
      assert_raises(::ArgumentError) { MixinBot.utils.decode_key('++//!!==') }
    end

    def test_decode_key_passes_through_six_digit_pin
      assert_equal '123456', MixinBot.utils.decode_key('123456')
    end

    def test_decode_key_strips_whitespace_around_six_digit_pin
      assert_equal '123456', MixinBot.utils.decode_key("123456\n")
    end

    def test_decode_key_hex_with_whitespace
      hex = 'ab' * 32
      assert_equal ['ab' * 32].pack('H*'), MixinBot.utils.decode_key(hex.dup.insert(8, ' '))
    end

    def test_decode_key_passes_through_raw_binary_key
      binary = "\xFB\xEF\xBE".b * 32
      assert_equal binary, MixinBot.utils.decode_key(binary)
    end

    def test_decode_key_base64_with_six_consecutive_digits
      # Base64url of a 32-byte Ed25519 seed that happens to contain "832354";
      # previously the unanchored /\d{6}/ sniff returned the text undecoded.
      key = 'y1_lyAWykJqEpx832354PKfcfHUSgdg1n1qeGviqs0Y'
      assert_equal 32, MixinBot.utils.decode_key(key).bytesize
    end

    def test_decode_key_base64_with_whitespace
      binary = "\xFB\xEF\xBE".b * 5
      spaced = Base64.urlsafe_encode64(binary).insert(8, ' ')
      assert_equal binary, MixinBot.utils.decode_key(spaced)
    end

    def test_decode_key_wrapped_base64_with_newlines
      binary = "\xFB\xEF\xBE".b * 5
      wrapped = Base64.urlsafe_encode64(binary).chars.each_slice(8).map(&:join).join("\n")
      assert_equal binary, MixinBot.utils.decode_key(wrapped)
    end

    def test_decode_key_rejects_non_base64_garbage
      assert_raises(::ArgumentError) { MixinBot.utils.decode_key('not base64!!!') }
    end

    def test_decode_key_rsa_private_key_header
      key = "-----BEGIN RSA PRIVATE KEY-----\r\nabc\\r\\ndef"
      assert_equal "-----BEGIN RSA PRIVATE KEY-----\nabc\ndef", MixinBot.utils.decode_key(key)
    end

    def test_decode_key_rsa_private_key_with_leading_whitespace
      key = "\n  -----BEGIN RSA PRIVATE KEY-----\r\nabc\\r\\ndef"
      assert_equal "-----BEGIN RSA PRIVATE KEY-----\nabc\ndef", MixinBot.utils.decode_key(key)
    end

    def test_decode_key_rejects_rsa_header_not_at_start
      # ^-anchored test previously kept the key unchanged when unrelated text
      # preceded the header; such a key now raises instead of being silently
      # passed through or decoded to garbage.
      key = "junk\n-----BEGIN RSA PRIVATE KEY-----\nabc"
      error = assert_raises(::ArgumentError) { MixinBot.utils.decode_key(key) }
      assert_includes error.message, 'text before the -----BEGIN RSA PRIVATE KEY----- header'
    end

    def test_digit_run_base64_session_key_becomes_ed25519_keypair
      # Regression for the reported symptom in #285: a base64url 32-byte seed
      # containing six consecutive digits previously reached Configuration
      # as undecoded text, so no 64-byte Ed25519 keypair was built and
      # access_token raised OpenSSL::PKey::PKeyError.
      key = 'y1_lyAWykJqEpx832354PKfcfHUSgdg1n1qeGviqs0Y'
      config = MixinBot::Configuration.new(app_id: 'a' * 8, session_id: 's' * 8, session_private_key: key)
      assert_equal 64, config.session_private_key.size
      assert_equal 32, config.session_private_key_curve25519.size
    end

    def test_decode_key_blank
      assert_nil MixinBot.utils.decode_key(nil)
      assert_nil MixinBot.utils.decode_key('')
    end
  end
end

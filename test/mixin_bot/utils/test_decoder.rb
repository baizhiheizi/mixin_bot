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

    def test_decode_key_passes_through_six_digit_pin
      assert_equal '123456', MixinBot.utils.decode_key('123456')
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

    def test_decode_key_requires_rsa_header_at_start
      # ^-anchored test previously kept the key unchanged when unrelated text
      # preceded the header; only a key that starts with the header is RSA now.
      key = "junk\n-----BEGIN RSA PRIVATE KEY-----\nabc"
      refute_equal key, MixinBot.utils.decode_key(key)
    end

    def test_decode_key_blank
      assert_nil MixinBot.utils.decode_key(nil)
      assert_nil MixinBot.utils.decode_key('')
    end
  end
end

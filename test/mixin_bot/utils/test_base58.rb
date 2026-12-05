# frozen_string_literal: true

require 'test_helper'
# dev-only: the oracle this gem's own Base58 is checked against
require 'base58'

module MixinBot
  # The base58 of Mixin addresses, against the base58 gem whose per-digit big
  # integer arithmetic it replaces.
  class TestBase58 < Minitest::Test
    def setup
      super
      @base58 = MixinBot::Utils::Base58
    end

    def test_known_vectors
      {
        'hello world' => 'StV1DL6CwTryKyV',
        'Hello World!' => '2NEpo7TZRRrLZSi2U',
        'abc' => 'ZiCa',
        "\0hello world" => '1StV1DL6CwTryKyV',
        "\0\0\0" => '111'
      }.each do |bytes, digits|
        bytes = bytes.b

        assert_equal digits, @base58.encode(bytes), bytes.inspect
        assert_equal bytes, @base58.decode(digits), digits
      end
    end

    def test_matches_the_base58_gem_on_random_input
      rng = Random.new(58)

      300.times do
        bytes = ("\0".b * rng.rand(0..5)) + rng.bytes(rng.rand(0..100))
        digits = @base58.encode(bytes)

        assert_equal Base58.binary_to_base58(bytes, :bitcoin), digits, bytes.unpack1('H*')
        assert_equal bytes, @base58.decode(digits), digits
        assert_equal Base58.base58_to_binary(digits, :bitcoin), @base58.decode(digits), digits
        assert_equal Encoding::UTF_8, digits.encoding
        assert_equal Encoding::ASCII_8BIT, @base58.decode(digits).encoding
      end
    end

    # The gem writes the value 0 as one digit, an empty input included, and
    # leaves the last digit of an all-+1+ string to stand for a zero byte.
    def test_reads_and_writes_zeros_as_the_gem_does
      assert_equal '1', @base58.encode(''.b)
      assert_equal ['', '1', '11', '111'].map { |digits| @base58.decode(digits).unpack1('H*') }, %w[00 00 0000 000000]

      (1..8).each do |length|
        assert_equal '1' * length, @base58.encode("\0".b * length)
        assert_equal "\0".b * length, @base58.decode('1' * length)
      end
    end

    def test_rejects_a_byte_that_is_not_a_digit
      ['0', 'O', 'I', 'l', '12 3', "1\xFF".b, "2\u{00E9}"].each do |string|
        error = assert_raises(::ArgumentError) { @base58.decode(string) }

        assert_equal 'Value passed not a valid Base58 String.', error.message, string.inspect
      end
    end

    def test_encodes_binary_strings_only_as_the_gem_does
      error = assert_raises(::ArgumentError) { @base58.encode('hello world') }

      assert_equal 'Value passed is not binary.', error.message
      assert_raises(::ArgumentError) { @base58.encode(5) }
    end
  end
end

# frozen_string_literal: true

module MixinBot
  module Utils
    # Minimal scalar arithmetic modulo the Ed25519 subgroup order L, replacing
    # JOSE::JWA::FieldElement without pulling in the `jose` gem.
    class Scalar
      L = (1 << 252) + 27_742_317_777_372_353_535_851_937_790_883_648_493

      attr_reader :x

      def initialize(value, modulus = L)
        @modulus = modulus
        @x = value % modulus
      end

      def self.from_bytes(raw, modulus = L)
        new(int_from_le(raw), modulus)
      end

      def self.clamp(bytes, modulus = L)
        clamped = bytes.bytes
        clamped[0] &= 248
        clamped[31] &= 127
        clamped[31] |= 64
        new(int_from_le(clamped.pack('C*')), modulus)
      end

      def self.int_from_le(raw)
        OpenSSL::BN.new(raw.reverse, 2).to_i
      end

      def to_i
        @x
      end

      def +(other)
        self.class.new(@x + other.to_i, @modulus)
      end

      def *(other)
        self.class.new(@x * other.to_i, @modulus)
      end

      WORD_MASK = (1 << 64) - 1

      def to_bytes(bits = 256)
        return [@x & WORD_MASK, (@x >> 64) & WORD_MASK, (@x >> 128) & WORD_MASK, (@x >> 192) & WORD_MASK].pack('Q<4') if bits == 256

        length = (bits + 7) / 8
        value = @x
        out = String.new(encoding: Encoding::BINARY, capacity: length)
        while value.positive?
          out << (value & 0xff)
          value >>= 8
        end
        out.bytesize < length ? out.ljust(length, "\0".b) : out
      end
    end
  end
end

# frozen_string_literal: true

module MixinBot
  module Utils
    ##
    # Base58 with the bitcoin alphabet, the one Mixin addresses use. It
    # reads and writes what the base58 gem does, without that gem's big
    # integer arithmetic per digit: digits are converted ten at a time
    # (58**10 fits in a machine integer) around a few big integer operations
    # per value, which is what addresses and invoices spend most of their
    # time on.
    #
    # @api private
    module Base58
      ALPHABET = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'
      # the digit value of every alphabet byte; nil anywhere else
      DIGITS = ALPHABET.each_byte.with_index.to_h.freeze
      # the digit for the value 0, which also stands for a leading zero byte
      ONE = '1'

      CHUNK_DIGITS = 10
      CHUNK_BASE = 58**CHUNK_DIGITS

      module_function

      ##
      # Base58 of a binary String, a leading +1+ per leading zero byte.
      #
      # @param binary [String] the bytes, ASCII-8BIT
      # @return [String] the digits, UTF-8 as the base58 gem returns them
      # @raise [::ArgumentError] unless +binary+ is a binary String, as the gem insists
      #
      def encode(binary)
        raise ::ArgumentError, 'Value passed is not a String.' unless binary.is_a?(String)
        raise ::ArgumentError, 'Value passed is not binary.' unless binary.encoding == Encoding::ASCII_8BIT

        integer = binary.unpack1('H*').to_i(16)
        zero = integer.zero?
        digits = +''
        while integer >= CHUNK_BASE
          integer, chunk = integer.divmod(CHUNK_BASE)
          CHUNK_DIGITS.times do
            digits << ALPHABET.getbyte(chunk % 58)
            chunk /= 58
          end
        end
        while integer.positive?
          digits << ALPHABET.getbyte(integer % 58)
          integer /= 58
        end
        digits.reverse!

        leading = 0
        leading += 1 while leading < binary.bytesize && binary.getbyte(leading).zero?
        # the gem writes the value 0 as one digit, an empty input included
        leading -= 1 if zero

        (leading.positive? ? ONE * leading : '') + (digits.empty? ? ONE : digits)
      end

      ##
      # The bytes of a base58 String, each leading +1+ being a zero byte.
      #
      # @param string [String] the digits
      # @return [String] an ASCII-8BIT String
      # @raise [::ArgumentError] if +string+ has a byte that is not a digit
      #
      def decode(string)
        integer = 0
        chunk = 0
        scale = 1
        string.each_byte do |byte|
          digit = DIGITS[byte]
          raise ::ArgumentError, 'Value passed not a valid Base58 String.' unless digit

          chunk = (chunk * 58) + digit
          scale *= 58
          next unless scale == CHUNK_BASE

          integer = (integer * CHUNK_BASE) + chunk
          chunk = 0
          scale = 1
        end
        integer = (integer * scale) + chunk

        leading = 0
        leading += 1 while leading < string.bytesize && string.getbyte(leading) == 49
        # an all-+1+ string (or an empty one) is zeros only: the gem leaves the last one to the value
        leading -= 1 if integer.zero?

        hex = integer.to_s(16)
        hex = "0#{hex}" if hex.size.odd?
        leading.positive? ? ("\0".b * leading) + [hex].pack('H*') : [hex].pack('H*')
      end
    end
  end
end

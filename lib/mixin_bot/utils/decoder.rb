# frozen_string_literal: true

module MixinBot
  module Utils
    module Decoder
      RSA_HEADER = '-----BEGIN RSA PRIVATE KEY-----'

      def decode_key(key)
        return if Support.blank?(key)

        # Sniff text formats against whitespace-free copies so keys copied out
        # of hand-crafted keystores (stray spaces, wrapped lines, trailing
        # newlines) still decode; the raw-binary pass-through must keep
        # checking the original string, since removing whitespace could
        # change its size.
        stripped = key.strip
        compact = key.gsub(/\s+/, '')

        if compact.match?(/\A\h{64,}\z/i)
          [compact].pack('H*')
        elsif stripped.start_with?(RSA_HEADER)
          stripped.gsub('\\r\\n', "\n").gsub("\r\n", "\n")
        elsif stripped.include?(RSA_HEADER)
          # ::ArgumentError, matching the out-of-alphabet raise from
          # Base64.urlsafe_decode64 below, so callers can rescue one class
          # for every malformed text key.
          raise ::ArgumentError, "text before the #{RSA_HEADER} header"
        elsif compact.match?(/\A\d{6}\z/)
          compact
        elsif (key.size % 32).zero?
          key
        else
          begin
            Support::Base64.urlsafe_decode64(compact)
          rescue ::ArgumentError
            Support::Base64.strict_decode64(compact)
          end
        end
      end

      def decode_raw_transaction(hex)
        MixinBot::Transaction.new(hex:).decode.to_h
      end

      ##
      # Big-endian unsigned 16-bit integer from an Array of bytes.
      #
      # @param bytes [Array<Integer>] most significant byte first
      # @return [Integer, nil] nil when +bytes+ is shorter than 2 elements
      # @raise [MixinBot::ArgumentError] if +bytes+ is not an Array
      # @see #unpack_uint16
      #
      def decode_uint16(bytes)
        raise ArgumentError, "only support bytes #{bytes}" unless bytes.is_a?(Array)

        bytes.reverse.pack('C*').unpack1('S*')
      end

      ##
      # Big-endian unsigned 32-bit integer from an Array of bytes.
      #
      # @param bytes [Array<Integer>] most significant byte first
      # @return [Integer, nil] nil when +bytes+ is shorter than 4 elements
      # @raise [MixinBot::ArgumentError] if +bytes+ is not an Array
      # @see #unpack_uint32
      #
      def decode_uint32(bytes)
        raise ArgumentError, "only support bytes #{bytes}" unless bytes.is_a?(Array)

        bytes.reverse.pack('C*').unpack1('L*')
      end

      ##
      # Big-endian unsigned 64-bit integer from an Array of bytes.
      #
      # @param bytes [Array<Integer>] most significant byte first
      # @return [Integer, nil] nil when +bytes+ is shorter than 8 elements
      # @raise [MixinBot::ArgumentError] if +bytes+ is not an Array
      # @see #unpack_uint64
      #
      def decode_uint64(bytes)
        raise ArgumentError, "only support bytes #{bytes}" unless bytes.is_a?(Array)

        bytes.reverse.pack('C*').unpack1('Q*')
      end

      ##
      # Big-endian integer value of an Array of bytes; an empty Array reads as +0+.
      #
      # @param bytes [Array<Integer>] most significant byte first
      # @return [Integer]
      # @raise [MixinBot::ArgumentError] if +bytes+ is not an Array
      # @see #unpack_int
      #
      def decode_int(bytes)
        raise ArgumentError, "only support bytes #{bytes}" unless bytes.is_a?(Array)

        bytes.reduce(0) { |sum, byte| (sum << 8) + byte }
      end

      ##
      # Reads a big-endian unsigned 16-bit integer from the first 2 bytes of a binary String.
      #
      # @param bytes [String]
      # @return [Integer, nil] nil when +bytes+ is shorter than 2 bytes
      # @raise [MixinBot::ArgumentError] if +bytes+ is not a String
      # @see #decode_uint16
      #
      def unpack_uint16(bytes)
        raise ArgumentError, "only support binary #{bytes}" unless bytes.is_a?(String)

        bytes.unpack1('n')
      end

      ##
      # Reads a big-endian unsigned 32-bit integer from the first 4 bytes of a binary String.
      #
      # @param bytes [String]
      # @return [Integer, nil] nil when +bytes+ is shorter than 4 bytes
      # @raise [MixinBot::ArgumentError] if +bytes+ is not a String
      # @see #decode_uint32
      #
      def unpack_uint32(bytes)
        raise ArgumentError, "only support binary #{bytes}" unless bytes.is_a?(String)

        bytes.unpack1('N')
      end

      ##
      # Reads a big-endian unsigned 64-bit integer from the first 8 bytes of a binary String.
      #
      # @param bytes [String]
      # @return [Integer, nil] nil when +bytes+ is shorter than 8 bytes
      # @raise [MixinBot::ArgumentError] if +bytes+ is not a String
      # @see #decode_uint64
      #
      def unpack_uint64(bytes)
        raise ArgumentError, "only support binary #{bytes}" unless bytes.is_a?(String)

        bytes.unpack1('Q>')
      end

      ##
      # Reads the big-endian integer value of every byte in a binary String; an empty String reads as +0+.
      #
      # @param bytes [String]
      # @return [Integer]
      # @raise [MixinBot::ArgumentError] if +bytes+ is not a String
      # @see #decode_int
      #
      def unpack_int(bytes)
        raise ArgumentError, "only support binary #{bytes}" unless bytes.is_a?(String)

        MixinBot::Utils::Cursor.new(bytes).read_int(bytes.bytesize)
      end

      def hex_to_uuid(hex)
        MixinBot::UUID.new(hex:).unpacked
      end
    end
  end
end

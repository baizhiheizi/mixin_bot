# frozen_string_literal: true

module MixinBot
  module Utils
    ##
    # Forward-only reader over a binary String.
    #
    # This is the decode-side counterpart of building a payload with
    # +String#<<+ on a binary buffer: the cursor walks the original string
    # with +byteslice+/+getbyte+ instead of materialising it as an Array of
    # Integers, so nothing is copied until it is read and truncated input
    # fails at the field that is missing rather than decoding short values.
    #
    # The underlying string is never mutated. Every reader except {#peek}
    # advances the cursor and raises {MixinBot::ArgumentError} when fewer
    # bytes remain than the field needs.
    #
    # @example Read a big-endian, length-prefixed field
    #   cursor = MixinBot::Utils::Cursor.new("\x00\x04test".b)
    #   cursor.read_uint16   # => 4
    #   cursor.read(4)       # => "test"
    #   cursor.empty?        # => true
    #
    class Cursor
      ##
      # @return [Integer] byte offset of the next read
      attr_reader :pos

      ##
      # @param bytes [String] the string to read from; it is never mutated. Any other
      #   encoding than ASCII-8BIT is copied once so that every slice read is binary.
      # @param pos [Integer] byte offset to start at
      def initialize(bytes, pos = 0)
        @bytes = bytes.encoding == Encoding::ASCII_8BIT ? bytes : bytes.b
        @pos = pos
      end

      ##
      # Returns the next +count+ bytes and advances the cursor.
      #
      # @param count [Integer] number of bytes to read
      # @return [String] an ASCII-8BIT String of +count+ bytes
      # @raise [MixinBot::ArgumentError] if fewer than +count+ bytes remain
      def read(count)
        ensure_available!(count)
        slice = @bytes.byteslice(@pos, count)
        @pos += count
        slice
      end

      ##
      # Reads an unsigned 8-bit integer (one byte) in big-endian order.
      #
      # @return [Integer]
      # @raise [MixinBot::ArgumentError] if the cursor is at the end
      def read_uint8
        ensure_available!(1)
        value = @bytes.getbyte(@pos)
        @pos += 1
        value
      end

      ##
      # Reads an unsigned 16-bit integer in big-endian order ({MixinBot::Utils::Encoder#pack_uint16} layout).
      #
      # @return [Integer]
      # @raise [MixinBot::ArgumentError] if fewer than 2 bytes remain
      def read_uint16
        read_packed(2, 'n')
      end

      ##
      # Reads an unsigned 32-bit integer in big-endian order ({MixinBot::Utils::Encoder#pack_uint32} layout).
      #
      # @return [Integer]
      # @raise [MixinBot::ArgumentError] if fewer than 4 bytes remain
      def read_uint32
        read_packed(4, 'N')
      end

      ##
      # Reads an unsigned 64-bit integer in big-endian order ({MixinBot::Utils::Encoder#pack_uint64} layout).
      #
      # @return [Integer]
      # @raise [MixinBot::ArgumentError] if fewer than 8 bytes remain
      def read_uint64
        read_packed(8, 'Q>')
      end

      ##
      # Reads a big-endian integer of +count+ bytes ({MixinBot::Utils::Encoder#pack_int} layout).
      # Zero bytes read as +0+.
      #
      # @param count [Integer] number of bytes to read
      # @return [Integer]
      # @raise [MixinBot::ArgumentError] if fewer than +count+ bytes remain
      def read_int(count)
        # Repeated shifts copy a growing big integer for every byte. Parse wide
        # fields in native code, keeping the small-amount path allocation-free.
        return read(count).unpack1('H*').to_i(16) if count > 8
        return read_uint64 if count == 8

        ensure_available!(count)
        value = 0
        offset = @pos
        last = offset + count
        while offset < last
          value = (value << 8) | @bytes.getbyte(offset)
          offset += 1
        end
        @pos = last
        value
      end

      ##
      # Returns up to +count+ bytes without advancing the cursor.
      #
      # @param count [Integer] number of bytes to look at
      # @return [String] an ASCII-8BIT String, shorter than +count+ bytes near the end of the input
      def peek(count)
        @bytes.byteslice(@pos, count)
      end

      ##
      # @return [Integer] number of bytes left to read
      def size
        @bytes.bytesize - @pos
      end

      ##
      # @return [Boolean] true when every byte has been read
      def empty?
        size.zero?
      end

      private

      def read_packed(count, format)
        ensure_available!(count)
        value = @bytes.unpack1(format, offset: @pos)
        @pos += count
        value
      end

      def ensure_available!(count)
        return if !count.negative? && @pos + count <= @bytes.bytesize

        raise ArgumentError, "not enough bytes: need #{count} at #{pos}, have #{size}"
      end
    end
  end
end

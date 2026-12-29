# frozen_string_literal: true

module MixinBot
  module Utils
    module Encoder
      def encode_raw_transaction(txn)
        if txn.is_a? String
          begin
            txn = JSON.parse txn
          rescue JSON::ParserError
            txn
          end
        end

        raise ArgumentError, "#{txn} is not a valid json" unless txn.is_a? Hash

        txn = Support::IndifferentHash.from(txn)

        MixinBot::Transaction.new(**txn).encode.hex
      end

      ##
      # Big-endian unsigned 16-bit integer as an Array of bytes.
      #
      # @param int [Integer] values outside 0..65_535 keep only their low 16 bits, as +Array#pack+ does
      # @return [Array<Integer>] 2 bytes, most significant first
      # @raise [MixinBot::ArgumentError] if +int+ is not an Integer
      # @see #pack_uint16
      #
      def encode_uint16(int)
        pack_uint16(int).bytes
      end

      ##
      # Big-endian unsigned 32-bit integer as an Array of bytes.
      #
      # @param int [Integer] values outside 0..4_294_967_295 keep only their low 32 bits, as +Array#pack+ does
      # @return [Array<Integer>] 4 bytes, most significant first
      # @raise [MixinBot::ArgumentError] if +int+ is not an Integer
      # @see #pack_uint32
      #
      def encode_uint32(int)
        pack_uint32(int).bytes
      end

      ##
      # Big-endian unsigned 64-bit integer as an Array of bytes.
      #
      # @param int [Integer] values outside 0..2^64-1 keep only their low 64 bits, as +Array#pack+ does
      # @return [Array<Integer>] 8 bytes, most significant first
      # @raise [MixinBot::ArgumentError] if +int+ is not an Integer
      # @see #pack_uint64
      #
      def encode_uint64(int)
        pack_uint64(int).bytes
      end

      ##
      # Big-endian varint-style encoding for deposit amounts (integer or decimal string).
      #
      def bytes_of(amount)
        int =
          case amount
          when Integer then amount
          when String then Integer(amount, 10)
          else amount.to_i
          end
        encode_int(int)
      end

      ##
      # Minimal big-endian integer as an Array of bytes: no leading zero bytes, zero as +[0]+.
      #
      # @param int [Integer]
      # @return [Array<Integer>] most significant byte first
      # @raise [MixinBot::ArgumentError] if +int+ is not a non-negative Integer
      # @see #pack_int
      #
      def encode_int(int)
        pack_int(int).bytes
      end

      ##
      # Packs an unsigned 16-bit integer in big-endian order: the binary String form of {#encode_uint16}.
      #
      # @param int [Integer] values outside 0..65_535 keep only their low 16 bits, as +Array#pack+ does
      # @return [String] 2-byte binary String
      # @raise [MixinBot::ArgumentError] if +int+ is not an Integer
      #
      def pack_uint16(int)
        raise ArgumentError, "only support int #{int}" unless int.is_a?(Integer)

        [int].pack('n')
      end

      ##
      # Packs an unsigned 32-bit integer in big-endian order: the binary String form of {#encode_uint32}.
      #
      # @param int [Integer] values outside 0..4_294_967_295 keep only their low 32 bits, as +Array#pack+ does
      # @return [String] 4-byte binary String
      # @raise [MixinBot::ArgumentError] if +int+ is not an Integer
      #
      def pack_uint32(int)
        raise ArgumentError, "only support int #{int}" unless int.is_a?(Integer)

        [int].pack('N')
      end

      ##
      # Packs an unsigned 64-bit integer in big-endian order: the binary String form of {#encode_uint64}.
      #
      # @param int [Integer] values outside 0..2^64-1 keep only their low 64 bits, as +Array#pack+ does
      # @return [String] 8-byte binary String
      # @raise [MixinBot::ArgumentError] if +int+ is not an Integer
      #
      def pack_uint64(int)
        raise ArgumentError, "only support int #{int}" unless int.is_a?(Integer)

        [int].pack('Q>')
      end

      ##
      # Packs an integer in minimal big-endian form (see {#encode_int}): no leading zero bytes, zero as a single 0x00.
      #
      # @param int [Integer]
      # @return [String] 1+ byte binary String
      # @raise [MixinBot::ArgumentError] if +int+ is not a non-negative Integer
      #
      def pack_int(int)
        raise ArgumentError, 'not integer' unless int.is_a?(Integer)
        raise ArgumentError, "not non-negative integer #{int}" if int.negative?

        return "\x00".b if int.zero?

        hex = int.to_s(16)
        hex = "0#{hex}" if hex.length.odd?
        [hex].pack('H*')
      end

      def nft_memo(collection, token, extra)
        MixinBot::Nfo.new(
          collection:,
          token:,
          extra:
        ).mint_memo
      end
    end
  end
end

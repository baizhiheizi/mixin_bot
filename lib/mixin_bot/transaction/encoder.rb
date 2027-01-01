# frozen_string_literal: true

module MixinBot
  class Transaction
    ##
    # Builds the binary encoding for a {Transaction} instance.
    #
    # The encoding is accumulated in one binary String buffer: hex fields are
    # +pack('H*')+ed straight into it and integers appended with the
    # +MixinBot.utils.pack_*+ helpers, so no intermediate Array of bytes is built.
    #
    class Encoder
      def initialize(transaction)
        @tx = transaction
      end

      def encode(compute_hash: true)
        unless @tx.version.is_a?(Integer) && @tx.version.between?(Transaction::TX_VERSION, Transaction::SAFE_TX_VERSION)
          raise InvalidTransactionFormatError, 'unsupported transaction version'
        end

        raise InvalidTransactionFormatError, 'asset is required' if Support.blank?(@tx.asset)
        raise InvalidTransactionFormatError, 'inputs is required' if Support.blank?(@tx.inputs)
        raise InvalidTransactionFormatError, 'outputs is required' if Support.blank?(@tx.outputs)

        bytes = +''.b
        bytes << Transaction::MAGIC_BINARY
        bytes << [0, @tx.version].pack('CC')
        bytes << fixed_hex(@tx.asset, 32)

        encode_inputs bytes
        encode_outputs bytes
        encode_references bytes if @tx.version >= Transaction::REFERENCES_TX_VERSION

        extra_bytes = @tx.extra.b
        raise InvalidTransactionFormatError, 'extra is too long' if extra_bytes.bytesize > @tx.max_extra_size

        bytes << MixinBot.utils.pack_uint32(extra_bytes.bytesize)
        bytes << extra_bytes
        signature_offset = bytes.bytesize
        if @tx.aggregated.nil?
          encode_signatures bytes
        else
          encode_aggregated_signature bytes
        end

        if @tx.safe_wire?
          raise InvalidTransactionFormatError, 'transaction is too large' if bytes.bytesize > @tx.max_extra_size

          if compute_hash
            payload = bytes.bytesize == signature_offset + 2 ? bytes : bytes.byteslice(0, signature_offset) << Transaction::NULL_BINARY
            @tx.hash = MixinBot::Crypto::Blake3.hexdigest(payload)
          end
        elsif compute_hash
          @tx.hash = MixinBot.utils.sha3_256_hex(bytes)
        end
        @tx.hex = bytes.unpack1('H*')

        @tx
      end

      def signature_bytes
        bytes = +''.b
        encode_signatures bytes
        bytes
      end

      private

      # Appends +string+ preceded by its uint16 byte length.
      def append_uint16_sized(bytes, string)
        exceeds_limit = @tx.safe_wire? && string.bytesize > Transaction::MAX_ENCODE_INT
        raise InvalidTransactionFormatError, 'field exceeds uint16 capacity' if exceeds_limit

        bytes << MixinBot.utils.pack_uint16(string.bytesize)
        bytes << string
      end

      def fixed_hex(value, size)
        if @tx.safe_wire? && (!value.is_a?(String) || value.bytesize != size * 2 || !value.match?(/\A\h+\z/))
          raise InvalidTransactionFormatError, "expected #{size} bytes of hex"
        end

        [value].pack('H*')
      end

      def wire_amount(amount)
        return MixinBot.utils.pack_int((amount.to_d * 100_000_000).round) unless @tx.safe_wire?

        integer = MixinBot.utils.safe_amount_units(amount)
        integer.zero? ? ''.b : MixinBot.utils.pack_int(integer)
      end

      def append_count(bytes, size)
        raise InvalidTransactionFormatError, 'too many items' if @tx.safe_wire? && size > Transaction::SAFE_SLICE_LIMIT

        bytes << MixinBot.utils.pack_uint16(size)
      end

      def encode_inputs(bytes)
        append_count bytes, @tx.inputs.size

        @tx.inputs.each do |input|
          if @tx.safe_wire? && !input['index'].between?(0, Transaction::SAFE_INPUT_INDEX_LIMIT)
            raise InvalidTransactionFormatError, 'invalid input index'
          end

          bytes << fixed_hex(input['hash'], 32)
          bytes << MixinBot.utils.pack_uint16(input['index'])

          genesis = input['genesis'] || ''
          if genesis.empty?
            bytes << Transaction::NULL_BINARY
          else
            append_uint16_sized bytes, [genesis].pack('H*')
          end

          deposit = input['deposit']
          if deposit.nil?
            bytes << Transaction::NULL_BINARY
          else
            bytes << Transaction::MAGIC_BINARY

            bytes << fixed_hex(deposit['chain'], 32)

            append_uint16_sized bytes, @tx.safe_wire? ? deposit['asset'].b : [deposit['asset']].pack('H*')

            append_uint16_sized bytes, @tx.safe_wire? ? deposit['transaction'].b : [deposit['transaction']].pack('H*')

            bytes << MixinBot.utils.pack_uint64(deposit['index'])

            amount = @tx.safe_wire? ? wire_amount(deposit['amount']) : MixinBot.utils.bytes_of(deposit['amount']).pack('C*')
            append_uint16_sized bytes, amount
          end

          mint = input['mint']
          if mint.nil?
            bytes << Transaction::NULL_BINARY
          else
            bytes << Transaction::MAGIC_BINARY

            group = mint['group'] || ''
            if group.empty?
              bytes << Transaction::NULL_BINARY
            else
              append_uint16_sized bytes, @tx.safe_wire? ? group.b : [group].pack('H*')
            end

            bytes << MixinBot.utils.pack_uint64(mint['batch'])

            append_uint16_sized bytes, @tx.safe_wire? ? wire_amount(mint['amount']) : MixinBot.utils.pack_int(mint['amount'])
          end
        end
      end

      def encode_outputs(bytes)
        append_count bytes, @tx.outputs.size

        @tx.outputs.each do |output|
          type = output['type'] || 0
          bytes << [0x00, type].pack('CC')

          append_uint16_sized bytes, wire_amount(output['amount'])

          keys = @tx.safe_wire? ? output.fetch('keys', []) : output['keys']
          append_count bytes, keys.size
          keys.each do |key|
            bytes << fixed_hex(key, 32)
          end

          mask = output['mask']
          bytes << (@tx.safe_wire? && Support.blank?(mask) ? ("\0".b * 32) : fixed_hex(mask, 32))

          append_uint16_sized bytes, [@tx.safe_wire? ? output['script'].to_s : output['script']].pack('H*')

          withdrawal = output['withdrawal']
          if withdrawal.nil?
            bytes << Transaction::NULL_BINARY
          elsif @tx.safe_wire?
            bytes << Transaction::MAGIC_BINARY
            append_uint16_sized bytes, withdrawal['address'].to_s.b
            append_uint16_sized bytes, withdrawal['tag'].to_s.b
          else
            bytes << Transaction::MAGIC_BINARY

            bytes << [withdrawal['chain']].pack('H*')

            append_uint16_sized bytes, [withdrawal['asset']].pack('H*')

            address = withdrawal['address'] || ''
            if address.empty?
              bytes << Transaction::NULL_BINARY
            else
              append_uint16_sized bytes, [address].pack('H*')
            end

            tag = withdrawal['tag'] || ''
            if tag.empty?
              bytes << Transaction::NULL_BINARY
            else
              append_uint16_sized bytes, [tag].pack('H*')
            end
          end
        end
      end

      def encode_references(bytes)
        references = Array(@tx.references)

        append_count bytes, references.size

        references.each do |reference|
          bytes << fixed_hex(reference, 32)
        end
      end

      def encode_aggregated_signature(bytes)
        bytes << MixinBot.utils.pack_uint16(Transaction::MAX_ENCODE_INT)
        bytes << MixinBot.utils.pack_uint16(Transaction::AGGREGATED_SIGNATURE_PREFIX)

        signature = fixed_hex(@tx.aggregated['signature'], 64)
        bytes << signature

        signers = @tx.aggregated['signers'] || []
        raise ArgumentError, 'too many aggregated signers' if signers.size > Transaction::MAX_ENCODE_INT

        if signers.empty?
          bytes << Transaction::AGGREGATED_SIGNATURE_ORDINAY_MASK.first
          bytes << Transaction::NULL_BINARY
          return
        end

        signers.each_with_index do |sig, i|
          raise ArgumentError, 'signers not sorted' if i.positive? && sig <= signers[i - 1]
          raise ArgumentError, 'invalid signer index' unless sig.between?(0, Transaction::MAX_ENCODE_INT)
        end

        max = signers.last
        sparse_threshold = @tx.safe_wire? ? signers.size * 2 : signature.bytesize
        if ((max / 8) + 1) > sparse_threshold
          bytes << Transaction::AGGREGATED_SIGNATURE_SPARSE_MASK.first
          bytes << MixinBot.utils.pack_uint16(signers.size)
          signers.each { |signer| bytes << MixinBot.utils.pack_uint16(signer) }
        else
          masks_bytes = Array.new((max / 8) + 1, 0)
          signers.each do |signer|
            masks_bytes[signer / 8] ^= (1 << (signer % 8))
          end
          bytes << Transaction::AGGREGATED_SIGNATURE_ORDINAY_MASK.first
          bytes << MixinBot.utils.pack_uint16(masks_bytes.size)
          bytes << masks_bytes.pack('C*')
        end
      end

      def encode_signatures(bytes)
        sl =
          if @tx.signatures.is_a? Array
            @tx.signatures.size
          else
            0
          end

        if sl >= Transaction::MAX_ENCODE_INT || (@tx.safe_wire? && sl > Transaction::SAFE_SLICE_LIMIT)
          raise ArgumentError, 'signatures overflow'
        end

        bytes << MixinBot.utils.pack_uint16(sl)

        if sl.positive?
          @tx.signatures.each do |signature|
            bytes << MixinBot.utils.pack_uint16(signature.keys.size)

            signature.keys.sort.each do |key|
              if @tx.safe_wire? && (!key.is_a?(Integer) || !key.between?(0, Transaction::MAX_ENCODE_INT))
                raise ArgumentError, 'invalid signature index'
              end

              signature_bytes = fixed_hex(signature[key], 64)
              raise ArgumentError, 'Signature should be 64 bytes' if signature_bytes.bytesize != 64

              bytes << MixinBot.utils.pack_uint16(key)
              bytes << signature_bytes
            end
          end
        end

        bytes
      end
    end
  end
end

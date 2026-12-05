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

      def encode
        raise InvalidTransactionFormatError, 'asset is required' if @tx.asset.blank?
        raise InvalidTransactionFormatError, 'inputs is required' if @tx.inputs.blank?
        raise InvalidTransactionFormatError, 'outputs is required' if @tx.outputs.blank?

        bytes = +''.b
        bytes << Transaction::MAGIC_BINARY
        bytes << [0, @tx.version].pack('CC')
        bytes << [@tx.asset].pack('H*')

        encode_inputs bytes
        encode_outputs bytes
        encode_references bytes if @tx.version >= Transaction::REFERENCES_TX_VERSION

        extra_bytes = @tx.extra.b
        raise InvalidTransactionFormatError, 'extra is too long' if extra_bytes.bytesize > Transaction::MAX_EXTRA_SIZE

        bytes << MixinBot.utils.pack_uint32(extra_bytes.bytesize)
        bytes << extra_bytes

        if @tx.aggregated.nil?
          encode_signatures bytes
        else
          encode_aggregated_signature bytes
        end

        @tx.hash = SHA3::Digest::SHA3_256.hexdigest bytes
        @tx.hex = bytes.unpack1('H*')

        @tx
      end

      private

      # Appends +string+ preceded by its uint16 byte length.
      def append_uint16_sized(bytes, string)
        bytes << MixinBot.utils.pack_uint16(string.bytesize)
        bytes << string
      end

      def encode_inputs(bytes)
        bytes << MixinBot.utils.pack_uint16(@tx.inputs.size)

        @tx.inputs.each do |input|
          bytes << [input['hash']].pack('H*')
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

            bytes << [deposit['chain']].pack('H*')

            append_uint16_sized bytes, [deposit['asset']].pack('H*')

            append_uint16_sized bytes, [deposit['transaction']].pack('H*')

            bytes << MixinBot.utils.pack_uint64(deposit['index'])

            append_uint16_sized bytes, MixinBot.utils.bytes_of(deposit['amount']).pack('C*')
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
              append_uint16_sized bytes, [group].pack('H*')
            end

            bytes << MixinBot.utils.pack_uint64(mint['batch'])

            append_uint16_sized bytes, MixinBot.utils.pack_int(mint['amount'])
          end
        end
      end

      def encode_outputs(bytes)
        bytes << MixinBot.utils.pack_uint16(@tx.outputs.size)

        @tx.outputs.each do |output|
          type = output['type'] || 0
          bytes << [0x00, type].pack('CC')

          append_uint16_sized bytes, MixinBot.utils.pack_int((output['amount'].to_d * 1e8).round)

          bytes << MixinBot.utils.pack_uint16(output['keys'].size)
          output['keys'].each do |key|
            bytes << [key].pack('H*')
          end

          bytes << [output['mask']].pack('H*')

          append_uint16_sized bytes, [output['script']].pack('H*')

          withdrawal = output['withdrawal']
          if withdrawal.nil?
            bytes << Transaction::NULL_BINARY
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

        bytes << MixinBot.utils.pack_uint16(references.size)

        references.each do |reference|
          bytes << [reference].pack('H*')
        end
      end

      def encode_aggregated_signature(bytes)
        bytes << MixinBot.utils.pack_uint16(Transaction::MAX_ENCODE_INT)
        bytes << MixinBot.utils.pack_uint16(Transaction::AGGREGATED_SIGNATURE_PREFIX)

        signature = [@tx.aggregated['signature']].pack('H*')
        bytes << signature

        signers = @tx.aggregated['signers'] || []
        if signers.empty?
          bytes << Transaction::AGGREGATED_SIGNATURE_ORDINAY_MASK.first
          bytes << Transaction::NULL_BINARY
          return
        end

        signers.each_with_index do |sig, i|
          raise ArgumentError, 'signers not sorted' if i.positive? && sig <= signers[i - 1]
          raise ArgumentError, 'signers not sorted' if sig > Transaction::MAX_ENCODE_INT
        end

        max = signers.last
        if ((max / 8) + 1) > signature.bytesize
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

        raise ArgumentError, 'signatures overflow' if sl == Transaction::MAX_ENCODE_INT

        bytes << MixinBot.utils.pack_uint16(sl)

        if sl.positive?
          @tx.signatures.each do |signature|
            bytes << MixinBot.utils.pack_uint16(signature.keys.size)

            signature.keys.sort.each do |key|
              signature_bytes = [signature[key]].pack('H*')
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

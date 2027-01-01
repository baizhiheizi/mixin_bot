# frozen_string_literal: true

module MixinBot
  class Transaction
    ##
    # Parses raw transaction bytes into a {Transaction} instance.
    #
    # The raw bytes are read through a {Utils::Cursor}, so a raw that ends
    # before every field is read raises {MixinBot::ArgumentError} at the
    # missing field instead of decoding short values.
    #
    class Decoder
      def initialize(transaction)
        @tx = transaction
      end

      def decode
        hex = @tx.hex
        raise ArgumentError, 'invalid transaction hex' unless hex.is_a?(String) && hex.bytesize.even? && hex.match?(/\A\h*\z/)

        raw = [hex].pack('H*')
        @buf = MixinBot::Utils::Cursor.new(raw)

        magic = @buf.read(2)
        raise ArgumentError, 'Not valid raw' unless magic == Transaction::MAGIC_BINARY

        @tx.version = @buf.read_uint16
        supported_version = @tx.version.between?(Transaction::TX_VERSION, Transaction::SAFE_TX_VERSION)
        raise ArgumentError, 'unsupported transaction version' unless supported_version
        raise ArgumentError, 'transaction is too large' if @tx.safe_wire? && raw.bytesize > @tx.max_extra_size

        @tx.hash = MixinBot.utils.sha3_256_hex(raw) unless @tx.safe_wire?
        @tx.asset = @buf.read(32).unpack1('H*')

        decode_inputs
        decode_outputs
        decode_references if @tx.version >= Transaction::REFERENCES_TX_VERSION

        extra_size = @buf.read_uint32
        raise ArgumentError, 'extra is too long' if @tx.safe_wire? && extra_size > @tx.max_extra_size

        @tx.extra = @buf.read(extra_size)

        signature_offset = @buf.pos
        num = @buf.read_uint16
        if num == Transaction::MAX_ENCODE_INT
          decode_aggregated_signature
        elsif num.positive?
          raise ArgumentError, 'too many signatures' if @tx.safe_wire? && num > Transaction::SAFE_SLICE_LIMIT

          decode_signatures num
        end
        if @tx.safe_wire?
          raise ArgumentError, 'trailing transaction bytes' unless @buf.empty?

          unsigned = num.zero? ? raw : raw.byteslice(0, signature_offset) << Transaction::NULL_BINARY
          @tx.hash = MixinBot::Crypto::Blake3.hexdigest(unsigned)
        end

        @tx
      end

      private

      def read_count
        count = @buf.read_uint16
        raise ArgumentError, 'too many items' if @tx.safe_wire? && count > Transaction::SAFE_SLICE_LIMIT

        count
      end

      def read_amount
        size = @buf.read_uint16
        raise ArgumentError, 'non-canonical transaction amount' if @tx.safe_wire? && size.positive? && @buf.peek(1) == "\0".b

        @buf.read_int(size)
      end

      def decode_inputs
        inputs_size = read_count
        @tx.inputs = []
        inputs_size.times do
          input = {}
          input['hash'] = @buf.read(32).unpack1('H*')
          input['index'] = @buf.read_uint16
          raise ArgumentError, 'invalid input index' if @tx.safe_wire? && input['index'] > Transaction::SAFE_INPUT_INDEX_LIMIT

          if @buf.peek(2) == Transaction::NULL_BINARY
            @buf.read(2)
          else
            genesis_size = @buf.read_uint16
            input['genesis'] = @buf.read(genesis_size).unpack1('H*')
          end

          if @buf.peek(2) == Transaction::NULL_BINARY
            @buf.read(2)
          else
            magic = @buf.read(2)
            raise ArgumentError, 'Not valid input' unless magic == Transaction::MAGIC_BINARY

            input['deposit'] = decode_deposit
          end

          if @buf.peek(2) == Transaction::NULL_BINARY
            @buf.read(2)
          else
            magic = @buf.read(2)
            raise ArgumentError, 'Not valid input' unless magic == Transaction::MAGIC_BINARY

            input['mint'] = decode_mint
          end

          @tx.inputs.push input
        end
      end

      def decode_deposit
        deposit = {}
        deposit['chain'] = @buf.read(32).unpack1('H*')

        asset_size = @buf.read_uint16
        asset = @buf.read(asset_size)
        deposit['asset'] = @tx.safe_wire? ? asset : asset.unpack1('H*')

        transaction_size = @buf.read_uint16
        transaction = @buf.read(transaction_size)
        deposit['transaction'] = @tx.safe_wire? ? transaction : transaction.unpack1('H*')

        deposit['index'] = @buf.read_uint64

        amount = read_amount
        deposit['amount'] = @tx.safe_wire? ? MixinBot.utils.format_safe_amount(amount) : amount

        deposit
      end

      def decode_mint
        mint = {}
        if @buf.peek(2) == Transaction::NULL_BINARY
          @buf.read(2)
        else
          group_size = @buf.read_uint16
          group = @buf.read(group_size)
          mint['group'] = @tx.safe_wire? ? group : group.unpack1('H*')
        end

        mint['batch'] = @buf.read_uint64
        amount = read_amount
        mint['amount'] = @tx.safe_wire? ? MixinBot.utils.format_safe_amount(amount) : amount

        mint
      end

      def decode_outputs
        outputs_size = read_count
        @tx.outputs = []
        outputs_size.times do
          output = {}

          prefix = @buf.read_uint8
          raise ArgumentError, 'invalid output prefix' if @tx.safe_wire? && !prefix.zero?

          output['type'] = @buf.read_uint8

          output['amount'] = MixinBot.utils.format_safe_amount(read_amount)

          output['keys'] = []
          keys_size = read_count
          keys_size.times do
            output['keys'].push @buf.read(32).unpack1('H*')
          end

          output['mask'] = @buf.read(32).unpack1('H*')

          script_size = @buf.read_uint16
          output['script'] = @buf.read(script_size).unpack1('H*')

          if @buf.peek(2) == Transaction::NULL_BINARY
            @buf.read(2)
          else
            magic = @buf.read(2)
            raise ArgumentError, 'Not valid output' unless magic == Transaction::MAGIC_BINARY

            output['withdrawal'] = decode_withdrawal
          end

          @tx.outputs.push output
        end
      end

      def decode_withdrawal
        return { 'address' => @buf.read(@buf.read_uint16), 'tag' => @buf.read(@buf.read_uint16) } if @tx.safe_wire?

        withdrawal = {}
        withdrawal['chain'] = @buf.read(32).unpack1('H*')

        asset_size = @buf.read_uint16
        withdrawal['asset'] = @buf.read(asset_size).unpack1('H*')

        if @buf.peek(2) == Transaction::NULL_BINARY
          @buf.read(2)
        else
          address_size = @buf.read_uint16
          withdrawal['address'] = @buf.read(address_size).unpack1('H*')
        end

        if @buf.peek(2) == Transaction::NULL_BINARY
          @buf.read(2)
        else
          tag_size = @buf.read_uint16
          withdrawal['tag'] = @buf.read(tag_size).unpack1('H*')
        end

        withdrawal
      end

      def decode_references
        references_size = read_count
        @tx.references = []

        references_size.times do
          @tx.references.push @buf.read(32).unpack1('H*')
        end
      end

      def decode_aggregated_signature
        @tx.aggregated = {}

        prefix = @buf.read_uint16
        raise ArgumentError, 'invalid aggregated' unless prefix == Transaction::AGGREGATED_SIGNATURE_PREFIX

        @tx.aggregated['signature'] = @buf.read(64).unpack1('H*')

        mask_type = @buf.read_uint8
        case mask_type
        when Transaction::AGGREGATED_SIGNATURE_ORDINAY_MASK.first
          masks_size = @buf.read_uint16
          raise ArgumentError, 'invalid signer mask size' if @tx.safe_wire? && masks_size > ((Transaction::MAX_ENCODE_INT / 8) + 1)

          signers = []
          masks_size.times do |i|
            mask = @buf.read_uint8
            8.times do |j|
              signers.push((i * 8) + j) if mask.allbits?(1 << j)
            end
          end
          @tx.aggregated['signers'] = signers
        when Transaction::AGGREGATED_SIGNATURE_SPARSE_MASK.first
          signers_size = @buf.read_uint16
          @tx.aggregated['signers'] = []
          signers_size.times do
            @tx.aggregated['signers'].push @buf.read_uint16
          end
        else
          raise ArgumentError, 'invalid aggregated signature mask'
        end

        raise ArgumentError, 'signers not sorted' unless @tx.aggregated['signers'].each_cons(2).all? { |a, b| a < b }

        signers = @tx.aggregated['signers']
        raise ArgumentError, 'too many aggregated signers' if signers.size > Transaction::MAX_ENCODE_INT

        mask_bytes = signers.empty? ? 0 : (signers.last / 8) + 1
        sparse = mask_type == Transaction::AGGREGATED_SIGNATURE_SPARSE_MASK.first
        canonical = sparse == (mask_bytes > signers.size * 2) && (sparse || masks_size == mask_bytes)
        raise ArgumentError, 'non-canonical aggregated signature mask' if @tx.safe_wire? && !canonical
      end

      def decode_signatures(num)
        @tx.signatures = []
        num.times do
          signature = {}

          keys_size = @buf.read_uint16
          previous_index = -1

          keys_size.times do
            index = @buf.read_uint16
            raise ArgumentError, 'signature indices must be sorted and unique' if @tx.safe_wire? && index <= previous_index

            signature[index] = @buf.read(64).unpack1('H*')
            previous_index = index
          end

          @tx.signatures << signature
        end
      end
    end
  end
end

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
        raw = [@tx.hex].pack('H*')
        @tx.hash = SHA3::Digest::SHA3_256.hexdigest raw
        @buf = MixinBot::Utils::Cursor.new(raw)

        magic = @buf.read(2)
        raise ArgumentError, 'Not valid raw' unless magic == Transaction::MAGIC_BINARY

        @tx.version = @buf.read_uint16
        @tx.asset = @buf.read(32).unpack1('H*')

        decode_inputs
        decode_outputs
        decode_references if @tx.version >= Transaction::REFERENCES_TX_VERSION

        extra_size = @buf.read_uint32
        @tx.extra = @buf.read(extra_size)

        num = @buf.read_uint16
        if num == Transaction::MAX_ENCODE_INT
          decode_aggregated_signature
        elsif num.positive?
          decode_signatures num
        end

        @tx
      end

      private

      def decode_inputs
        inputs_size = @buf.read_uint16
        @tx.inputs = []
        inputs_size.times do
          input = {}
          input['hash'] = @buf.read(32).unpack1('H*')
          input['index'] = @buf.read_uint16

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
        deposit['asset'] = @buf.read(asset_size).unpack1('H*')

        transaction_size = @buf.read_uint16
        deposit['transaction'] = @buf.read(transaction_size).unpack1('H*')

        deposit['index'] = @buf.read_uint64

        amount_size = @buf.read_uint16
        deposit['amount'] = @buf.read_int(amount_size)

        deposit
      end

      def decode_mint
        mint = {}
        if @buf.peek(2) == Transaction::NULL_BINARY
          @buf.read(2)
        else
          group_size = @buf.read_uint16
          mint['group'] = @buf.read(group_size).unpack1('H*')
        end

        mint['batch'] = @buf.read_uint64
        _amount_size = @buf.read_uint16
        mint['amount'] = @buf.read_int(_amount_size)

        mint
      end

      def decode_outputs
        outputs_size = @buf.read_uint16
        @tx.outputs = []
        outputs_size.times do
          output = {}

          @buf.read(1)
          output['type'] = @buf.read_uint8

          amount_size = @buf.read_uint16
          output['amount'] = format('%.8f', @buf.read_int(amount_size).to_f / 1e8).gsub(/\.?0+$/, '')

          output['keys'] = []
          keys_size = @buf.read_uint16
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
        references_size = @buf.read_uint16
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

        case @buf.read_uint8
        when Transaction::AGGREGATED_SIGNATURE_ORDINAY_MASK.first
          masks_size = @buf.read_uint16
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
          unless signers_size.zero?
            signers_size.times do
              @tx.aggregated['signers'].push @buf.read_uint16
            end
          end
        end
      end

      def decode_signatures(num)
        @tx.signatures = []
        num.times do
          signature = {}

          keys_size = @buf.read_uint16

          keys_size.times do
            index = @buf.read_uint16
            signature[index] = @buf.read(64).unpack1('H*')
          end

          @tx.signatures << signature
        end
      end
    end
  end
end

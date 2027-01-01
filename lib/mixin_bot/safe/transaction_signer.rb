# frozen_string_literal: true

module MixinBot
  module Safe
    # Signs canonical unsigned Safe transactions with one-time ghost keys.
    # Tests may replace signing via {.default_signer=} instead of prepending API modules.
    module TransactionSigner
      REQUIRED_ARGUMENTS = %i[raw utxos request spend_key].freeze

      class << self
        attr_accessor :default_signer

        def sign(config:, **)
          return default_signer.call(config:, **) if default_signer

          sign_real(config:, **)
        end

        def sign_real(config:, **kwargs)
          validate_args!(kwargs)
          raw = kwargs[:raw]
          transaction, encoder = decode_unsigned!(raw)
          RequestVerifier.verify_sign_request!(raw:, request: kwargs[:request])

          spend_key = MixinBot.utils.decode_key(kwargs[:spend_key]) || config.spend_key
          raise ArgumentError, 'spend_key must be at least 32 bytes' unless spend_key.is_a?(String) && spend_key.bytesize >= 32

          spend_digest = ::Digest::SHA512.digest(spend_key[...32])
          msg = transaction.safe_wire? ? [transaction.hash].pack('H*') : MixinBot::Crypto::Blake3.digest([raw].pack('H*'))
          y_scalar = MixinBot::Utils::Scalar.clamp(spend_digest[...32])

          transaction.signatures = sign_inputs(transaction, kwargs[:utxos], kwargs[:request], y_scalar, msg)
          signature_bytes = encoder.signature_bytes
          validate_signed_size!(transaction, raw, signature_bytes)
          raw[...-4].downcase + signature_bytes.unpack1('H*')
        end

        private

        def validate_args!(kwargs)
          return if REQUIRED_ARGUMENTS.all? { |param| kwargs.key?(param) }

          raise ArgumentError, "#{REQUIRED_ARGUMENTS.join(', ')} are needed for sign safe transaction"
        end

        def decode_unsigned!(raw)
          transaction = MixinBot::Transaction.new(hex: raw).decode
          raise ArgumentError, 'expected an unsigned transaction' if Support.present?(transaction.signatures) || transaction.aggregated

          encoder = MixinBot::Transaction::Encoder.new(transaction)
          unless encoder.encode(compute_hash: false).hex.casecmp?(raw)
            raise ArgumentError, 'transaction does not have canonical unsigned bytes'
          end

          [transaction, encoder]
        end

        def sign_inputs(transaction, utxos, request, y_scalar, msg)
          transaction.inputs.each_with_index.map do |input, index|
            utxo = utxos[index]
            unless utxo && input['hash'] == utxo['transaction_hash'] && input['index'] == utxo['output_index']
              raise ArgumentError, 'utxo not match'
            end

            x_scalar = parse_view_scalar!(request['views']&.[](index))
            key = (x_scalar + y_scalar).to_bytes(256)
            pub = MixinBot.utils.shared_public_key(key)
            key_index = utxo['keys'].index(pub.unpack1('H*'))
            raise ArgumentError, 'cannot find valid key' unless key_index.is_a?(Integer)

            { key_index => MixinBot.utils.sign_transaction_hash(msg, key:, public_key: pub).unpack1('H*') }
          end
        end

        def parse_view_scalar!(view_hex)
          raise ArgumentError, 'invalid transaction view scalar' unless view_hex.is_a?(String) && view_hex.match?(/\A\h{64}\z/)

          view = [view_hex].pack('H*')
          scalar = MixinBot.utils.scalar_from_bytes(view)
          raise ArgumentError, 'invalid transaction view scalar' unless view == scalar.to_bytes(256)

          scalar
        end

        def validate_signed_size!(transaction, raw, signature_bytes)
          return unless transaction.safe_wire? && ((raw.bytesize / 2) - 2 + signature_bytes.bytesize > transaction.max_extra_size)

          raise ArgumentError, 'signed transaction is too large'
        end
      end
    end
  end
end

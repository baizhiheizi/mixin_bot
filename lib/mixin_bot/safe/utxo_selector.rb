# frozen_string_literal: true

module MixinBot
  module Safe
    # Selects unspent Safe outputs covering a requested decimal amount (up to 256 UTXOs).
    module UtxoSelector
      MAX_INPUTS = 256
      DEFAULT_LIMIT = 250

      module_function

      def select(api, asset_id:, amount:)
        target = amount.to_d
        outputs = api.safe_outputs(state: 'unspent', asset: asset_id, limit: DEFAULT_LIMIT)['data']
        selected = []
        total_in = BigDecimal('0')

        outputs.each do |output|
          break if selected.size >= MAX_INPUTS

          selected << output
          total_in += output['amount'].to_d
          break if total_in >= target
        end

        raise_insufficient!(total_in, target, selected.size) if total_in < target
        selected
      end

      def raise_insufficient!(total_in, target, output_size)
        raise MixinBot::UtxoInsufficientError.new(
          'insufficient utxo',
          total_input: total_in,
          total_output: target,
          output_size:
        )
      end
    end
  end
end

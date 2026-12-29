# frozen_string_literal: true

module MixinBot
  class API
    ##
    # Transfer methods for sending assets on the Mixin Network.
    #
    module Transfer
      # Creates a transfer using the Safe API (preferred) or deprecated legacy
      # PIN + +opponent_id:+ form.
      #
      # @return [MixinBot::Models::ApiEnvelope, MixinBot::Models::SafeMultisigRequest]
      def create_transfer(pin = nil, **kwargs)
        if pin.is_a?(String) && Support.present?(kwargs[:opponent_id])
          create_legacy_transfer(pin, **kwargs)
        else
          create_safe_transfer(**(pin.is_a?(Hash) ? pin : kwargs))
        end
      end

      def send_transaction(**)
        create_safe_transfer(**)
      end
      alias send_transfer_transaction send_transaction
      alias send_transaction_with_outputs send_transaction

      def send_transaction_until_sufficient(**)
        create_safe_transfer(**)
      end

      def send_transaction_with_change_outputs(**)
        create_safe_transfer(**)
      end
      alias send_transaction_with_utxos_and_change_outputs send_transaction_with_change_outputs

      def create_safe_transfer(**)
        Safe::TransferPipeline.execute_single(self, **)
      end

      ##
      # Selects unspent outputs (up to 256) covering +amount+.
      #
      # @param asset_id [String] the asset UUID
      # @param amount [String, Float, BigDecimal] the amount needed
      # @return [Array<Hash>] selected UTXOs
      def build_utxos(asset_id:, amount:)
        Safe::UtxoSelector.select(self, asset_id:, amount:)
      end
    end
  end
end

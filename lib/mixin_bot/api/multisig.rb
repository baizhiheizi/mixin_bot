# frozen_string_literal: true

module MixinBot
  class API
    module Multisig
      def create_safe_multisig_request(request_id, raw, access_token: nil)
        client.post '/safe/multisigs', { request_id:, raw: }, access_token:
      end

      def sign_safe_multisig_request(request_id, raw, access_token: nil)
        client.post format('/safe/multisigs/%<request_id>s/sign', request_id:), raw:, access_token:
      end

      def unlock_safe_multisig_request(request_id, access_token: nil)
        client.post format('/safe/multisigs/%<request_id>s/unlock', request_id:), access_token:
      end

      def safe_multisig_request(request_id, access_token: nil)
        client.get format('/safe/multisigs/%<request_id>s', request_id:), access_token:
      end
      alias fetch_safe_multisig_request safe_multisig_request

      ##
      # Creates and signs a Safe multisig transfer in one call.
      #
      # @return [MixinBot::Models::SafeMultisigRequest]
      def create_safe_multisig_transfer(**)
        Safe::TransferPipeline.execute_multisig(self, **)
      end

      ##
      # Builds a Safe multisig raw transaction.
      #
      # @return [String] hex-encoded unsigned Safe transaction
      # rubocop:disable Metrics/ParameterLists, Lint/UnusedMethodArgument
      def create_multisig_raw_tx(senders:, receivers:, threshold:, inputs:, amount:, trace_id:,
                                 asset_id: nil, _asset_id: nil, extra: '')
        # rubocop:enable Metrics/ParameterLists, Lint/UnusedMethodArgument
        raise ArgumentError, 'senders should be a non-empty array' unless senders.is_a?(Array) && Support.present?(senders)
        raise ArgumentError, 'receivers should be a non-empty array' unless receivers.is_a?(Array) && Support.present?(receivers)
        raise ArgumentError, 'threshold must be a positive integer' unless threshold.is_a?(Integer) && threshold.positive?
        raise ArgumentError, 'threshold cannot exceed receivers' if threshold > receivers.length

        input_threshold = Safe::TransferPipeline.utxo_value(inputs.first, 'receivers_threshold') || threshold
        tx = build_safe_transaction(
          utxos: inputs,
          receivers: [{ members: receivers, threshold:, amount: }],
          change_receiver: { members: senders, threshold: input_threshold },
          extra:,
          trace_id:,
          spend_key: config.spend_key
        )
        MixinBot.utils.encode_raw_transaction(tx)
      end

      private

      def verify_safe_transaction_request!(request, raw:, request_id:)
        Safe::RequestVerifier.verify_transaction_request!(request, raw:, request_id:)
      end
    end
  end
end

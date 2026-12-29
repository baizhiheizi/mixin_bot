# frozen_string_literal: true

module MixinBot
  module Transfers
    ##
    # Executes the Safe pipeline for one transfer record:
    # build_utxos → build_safe_transaction → verify → sign → send, with the
    # transfer's trace id as the request id, so network-side deduplication
    # makes every retry safe.
    #
    # Outcome mapping:
    # - success → broadcast (transaction hash stored), then confirmed when the
    #   submission response carries the hash (it normally does);
    # - Safe multisig request → reconciling; {Reconcile} confirms from the
    #   trace snapshot once co-signers finish and the network includes it;
    # - definitive rejection (insufficient funds, invalid request, revoked
    #   multisig request, payload mismatch before signing, ...) → failed —
    #   never retried;
    # - indeterminate network outcome (timeout/connection loss around the
    #   submission) → reconciling — {Reconcile} resolves it;
    # - retryable API failure during reconciliation (rate limit, transient
    #   error, conflict, payload mismatch after UTXO drift) → stays
    #   reconciling so a live multisig request is not terminalized.
    #
    class Performer
      # Indeterminate-outcome network errors: the submission may or may not
      # have landed, so the transfer goes to reconciling rather than failed.
      NETWORK_ERRORS = [MixinBot::NetworkError, SocketError, Errno::ETIMEDOUT, Timeout::Error].freeze

      attr_reader :transfer, :api

      def initialize(transfer, api:)
        @transfer = transfer
        @api = api
      end

      ##
      # Runs the pipeline and records the outcome. Re-raises unexpected
      # (non-API, non-network) errors — those are bugs, left to the job
      # backend's retry policy, with the transfer still in its prior state.
      #
      # @return [MixinBot::Transfers::Performer]
      #
      def perform
        response = api.create_safe_transfer(
          asset_id: transfer.asset_id,
          amount: transfer.amount.to_d,
          members: [transfer.recipient_id],
          memo: transfer.memo.to_s,
          trace_id: transfer.trace_id
        )
        return record_multisig_request(response) if response.is_a?(MixinBot::Models::SafeMultisigRequest)

        data = response['data']
        data = data.first if data.is_a?(Array)
        data ||= {}

        transfer.transition_to!('broadcast', transaction_hash: data['transaction_hash'])
        transfer.transition_to!('confirmed', transaction_hash: data['transaction_hash']) if data['transaction_hash']
        self
      rescue MixinBot::MultisigRequestRevokedError => e
        fail_transfer(e)
      rescue MixinBot::MultisigRequestMismatchError => e
        reconciling? ? mark_reconciling(e) : fail_transfer(e)
      rescue MixinBot::APIError => e
        if reconciling? && retryable_reconcile_error?(e)
          mark_reconciling(e)
        else
          fail_transfer(e)
        end
      rescue MixinBot::NetworkError, SocketError, Errno::ETIMEDOUT, Timeout::Error => e
        mark_reconciling(e)
      end

      private

      def reconciling?
        transfer.state == 'reconciling'
      end

      def fail_transfer(error)
        transfer.transition_to!('failed', error: "#{error.class}: #{error.message}")
        self
      end

      def mark_reconciling(error)
        message = "#{error.class}: #{error.message}"
        Transfers.logger.call(:indeterminate, "#{message} (trace #{transfer.trace_id})")
        if reconciling?
          transfer.update!(error: message)
        else
          transfer.transition_to!('reconciling', error: message)
        end
        self
      end

      def retryable_reconcile_error?(error)
        MixinBot.retryable?(error) ||
          error.is_a?(MixinBot::ConflictError) ||
          (error.respond_to?(:throttle?) && error.throttle?)
      end

      def record_multisig_request(request)
        status = request.signed? ? 'is awaiting network confirmation' : 'is awaiting co-signers'
        transfer.transition_to!('reconciling',
                                error: "multisig request #{request['request_id']} #{status}")
        self
      end
    end
  end
end

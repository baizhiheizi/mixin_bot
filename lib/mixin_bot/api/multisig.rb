# frozen_string_literal: true

module MixinBot
  class API
    module Multisig
      def create_safe_multisig_request(request_id, raw, access_token: nil)
        path = '/safe/multisigs'
        payload = [{
          request_id:,
          raw:
        }]

        client.post path, *payload, access_token:
      end

      def sign_safe_multisig_request(request_id, raw, access_token: nil)
        path = format('/safe/multisigs/%<request_id>s/sign', request_id:)

        payload = {
          raw:
        }

        client.post path, **payload, access_token:
      end

      def unlock_safe_multisig_request(request_id, access_token: nil)
        path = format('/safe/multisigs/%<request_id>s/unlock', request_id:)

        client.post path, access_token:
      end

      def safe_multisig_request(request_id, access_token: nil)
        path = format('/safe/multisigs/%<request_id>s', request_id:)

        client.get path, access_token:
      end
      alias fetch_safe_multisig_request safe_multisig_request

      ##
      # Creates and signs a Safe multisig transfer in one call.
      #
      # Flow: build the transaction with a deterministic +trace_id+, create the
      # multisig request (+POST /safe/multisigs+), verify that the returned
      # +raw_transaction+ decodes to the same unsigned Blake3 payload hash as
      # the locally built transaction, reject revoked or mismatched requests,
      # sign with this member's +key_index+, and submit the signature
      # (+POST /safe/multisigs/:id/sign+).
      #
      # When the create response already carries a signed request at threshold
      # (for example a retry), it is returned without signing again.
      #
      # Accepts the same keywords as {#create_safe_transfer} (+members+,
      # +threshold+, +amount+, +asset_id+ or +utxos+, +memo+, +trace_id+ /
      # +request_id+, +spend_key+) or an explicit +receivers+ array of hashes
      # (+members+, +threshold+, +amount+; optionally +destination+ and +tag+).
      # Multi-receiver outputs, UUID or +XIN...+ mainnet recipients, and exact
      # matches without change are supported.
      #
      # A request below threshold (for example one signature of a 2-of-3
      # wallet) is returned as-is for the other members to sign. Pass
      # +require_signed: true+ (aliases +assert_signed:+, +require_threshold:+
      # and +assert_threshold:+) to raise
      # {MixinBot::MultisigSigningIncompleteError} instead.
      #
      # @return [MixinBot::Models::SafeMultisigRequest] the created or signed request
      # @raise [MixinBot::MultisigRequestMismatchError] if the returned payload does not match +raw+
      # @raise [MixinBot::MultisigRequestRevokedError] if the request was revoked
      # @raise [MixinBot::MultisigSigningIncompleteError] if +require_signed+ is set and the threshold is not met
      def create_safe_multisig_transfer(**kwargs)
        utxos = kwargs[:utxos]
        raise ArgumentError, 'utxos must be array' if Support.present?(utxos) && !utxos.is_a?(Array)

        receivers = build_safe_multisig_receivers(kwargs)
        asset_id = Support.present?(utxos) ? utxo_value(utxos.first, 'asset_id') : kwargs[:asset_id]
        raise ArgumentError, 'utxos or asset_id required' if Support.blank?(utxos) && Support.blank?(asset_id)

        request_id = kwargs[:request_id] || kwargs[:trace_id] || SecureRandom.uuid
        memo = kwargs[:memo] || kwargs[:extra] || ''
        utxos ||= build_utxos(asset_id:, amount: multisig_input_amount(receivers))

        tx = build_safe_transaction(
          utxos:,
          receivers:,
          change_receiver: kwargs[:change_receiver],
          ghosts: kwargs[:ghosts],
          references: kwargs[:references],
          extra: memo,
          trace_id: request_id,
          spend_key: kwargs[:spend_key]
        )
        raw = MixinBot.utils.encode_raw_transaction(tx)
        expected_hash = safe_multisig_payload_hash(raw, request_id:)

        request = extract_safe_multisig_request(create_safe_multisig_request(request_id, raw))
        verify_safe_multisig_request!(request, expected_hash:, request_id:)
        if request.signed? || multisig_signed_by_member?(request)
          request.assert_signed! if multisig_require_signed?(kwargs)
          return request
        end

        signed_raw = sign_safe_transaction(
          raw:,
          utxos:,
          request:,
          spend_key: kwargs[:spend_key]
        )

        signed_request = extract_safe_multisig_request(sign_safe_multisig_request(request_id, signed_raw))
        verify_signed_safe_multisig_request!(signed_request, expected_hash:, request_id:)
        signed_request.assert_signed! if multisig_require_signed?(kwargs)

        signed_request
      end

      ##
      # Builds a Safe multisig raw transaction.
      #
      # +threshold+ sizes the receiver output and must not exceed
      # +receivers.length+. The change output uses the input UTXOs'
      # +receivers_threshold+, and no change output is built on an exact match.
      #
      # @return [String] hex-encoded unsigned Safe transaction
      def create_multisig_raw_tx(_asset_id:, senders:, receivers:, threshold:, inputs:, amount:, trace_id:,
                                 extra: '')
        raise ArgumentError, 'senders should be a non-empty array' unless senders.is_a?(Array) && Support.present?(senders)
        raise ArgumentError, 'receivers should be a non-empty array' unless receivers.is_a?(Array) && Support.present?(receivers)
        raise ArgumentError, 'threshold must be a positive integer' unless threshold.is_a?(Integer) && threshold.positive?
        raise ArgumentError, 'threshold cannot exceed receivers' if threshold > receivers.length

        input_threshold = utxo_value(inputs.first, 'receivers_threshold') || threshold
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

      def build_safe_multisig_receivers(kwargs)
        if Support.present?(kwargs[:receivers])
          receivers = kwargs[:receivers]
          receivers = [receivers] if receivers.is_a?(Hash)
          raise ArgumentError, 'receivers must be an array' unless receivers.is_a?(Array)

          result = receivers.map do |receiver|
            raise ArgumentError, 'receiver must be a hash' unless receiver.is_a?(Hash)

            Support::IndifferentHash.from(receiver).slice(*%w[members threshold amount destination tag])
          end
          raise ArgumentError, 'receivers required' if result.empty?

          return result
        end

        members = [kwargs[:members]].flatten.compact
        raise ArgumentError, 'members required' if Support.blank?(members)
        raise ArgumentError, 'amount required' if Support.blank?(kwargs[:amount])

        [{
          members:,
          threshold: kwargs[:threshold] || members.length,
          amount: MixinBot.utils.safe_amount(kwargs[:amount])
        }]
      end

      def multisig_input_amount(receivers)
        units = receivers.sum { |receiver| MixinBot.utils.safe_amount_units(receiver[:amount]) }
        MixinBot.utils.format_safe_amount(units)
      end

      def multisig_require_signed?(kwargs)
        %i[require_signed require_threshold assert_signed assert_threshold].any? { |key| kwargs[key] }
      end

      def multisig_signed_by_member?(request)
        member_id = config.app_id.to_s
        return false if Support.blank?(member_id)

        Array(request['signers']).any? { |signer| signer.to_s.casecmp?(member_id) }
      end

      def multisig_utxos?(utxos)
        return false if Support.blank?(utxos)

        receivers = utxo_value(utxos.first, 'receivers')
        Array(receivers).size > 1
      end

      def utxo_value(utxo, key)
        return unless utxo.respond_to?(:[])

        utxo[key] || (utxo.respond_to?(:key?) && utxo.key?(key.to_sym) ? utxo[key.to_sym] : nil)
      end

      def extract_safe_multisig_request(response)
        return unless response

        data = response['data'] if response.respond_to?(:[])
        if data.nil? && response.is_a?(MixinBot::Models::SafeMultisigRequest)
          data = response.to_h
        elsif data.nil? && response.is_a?(Hash)
          data = response
        end

        item = data.is_a?(Array) ? data.first : data
        item = item.to_h if item.is_a?(MixinBot::Models::ApiEnvelope)
        return unless item.is_a?(Hash)

        MixinBot::Models::SafeMultisigRequest.new(Support::IndifferentHash.from(item))
      end

      def safe_multisig_payload_hash(raw, request_id: nil)
        hex = raw.to_s
        raise MixinBot::MultisigRequestMismatchError, "missing transaction payload for #{request_id}" if Support.blank?(hex)

        begin
          MixinBot::Transaction.new(hex:).decode.hash
        rescue MixinBot::Error, ::ArgumentError => e
          raise MixinBot::MultisigRequestMismatchError,
                "invalid transaction payload for #{request_id}: #{e.message}"
        end
      end

      def verify_multisig_request_id!(request, request_id:, label: 'multisig request')
        returned_id = request['request_id']
        return if Support.present?(returned_id) && returned_id.to_s.casecmp?(request_id.to_s)

        raise MixinBot::MultisigRequestMismatchError,
              "#{label} #{request_id} request_id mismatch: expected #{request_id}, got #{returned_id.inspect}"
      end

      def verify_safe_multisig_request!(request, expected_hash:, request_id:)
        raise MixinBot::MultisigRequestMismatchError, "missing multisig request #{request_id}" unless request

        if request.revoked?
          raise MixinBot::MultisigRequestRevokedError,
                "multisig request #{request_id} was revoked by #{request['revoked_by']}"
        end

        verify_multisig_request_id!(request, request_id:)

        returned_hash = safe_multisig_payload_hash(request['raw_transaction'], request_id:)
        unless returned_hash.casecmp?(expected_hash)
          raise MixinBot::MultisigRequestMismatchError,
                "multisig request #{request_id} payload mismatch: expected #{expected_hash}, got #{returned_hash}"
        end

        declared_hash = request['transaction_hash']
        if Support.present?(declared_hash) && !declared_hash.to_s.casecmp?(expected_hash)
          raise MixinBot::MultisigRequestMismatchError,
                "multisig request #{request_id} transaction_hash mismatch: " \
                "expected #{expected_hash}, got #{declared_hash}"
        end

        expected_hash
      end

      def verify_signed_safe_multisig_request!(request, expected_hash:, request_id:)
        raise MixinBot::MultisigRequestMismatchError, "missing signed multisig request #{request_id}" unless request

        if request.revoked?
          raise MixinBot::MultisigRequestRevokedError,
                "multisig request #{request_id} was revoked by #{request['revoked_by']}"
        end

        verify_multisig_request_id!(request, request_id:, label: 'signed multisig request')

        declared_hash = request['transaction_hash']
        if Support.present?(declared_hash) && !declared_hash.to_s.casecmp?(expected_hash)
          raise MixinBot::MultisigRequestMismatchError,
                "signed multisig request #{request_id} transaction_hash mismatch: " \
                "expected #{expected_hash}, got #{declared_hash.inspect}"
        end

        returned_raw = request['raw_transaction']
        return expected_hash if Support.blank?(returned_raw)

        returned_hash = safe_multisig_payload_hash(returned_raw, request_id:)
        return expected_hash if returned_hash.casecmp?(expected_hash)

        raise MixinBot::MultisigRequestMismatchError,
              "signed multisig request #{request_id} payload mismatch: expected #{expected_hash}, got #{returned_hash}"
      end

      def verify_safe_transaction_request!(request, raw:, request_id:)
        raise MixinBot::MultisigRequestMismatchError, "missing transaction request #{request_id}" unless request

        request = Support::IndifferentHash.from(request) if request.is_a?(Hash)
        if Support.present?(request['revoked_by'])
          raise MixinBot::MultisigRequestRevokedError,
                "transaction request #{request_id} was revoked by #{request['revoked_by']}"
        end

        verify_multisig_request_id!(request, request_id:, label: 'transaction request')

        expected_hash = safe_multisig_payload_hash(raw, request_id:)
        returned_hash = safe_multisig_payload_hash(request['raw_transaction'], request_id:)
        unless returned_hash.casecmp?(expected_hash)
          raise MixinBot::MultisigRequestMismatchError,
                "transaction request #{request_id} payload mismatch: expected #{expected_hash}, got #{returned_hash}"
        end

        declared_hash = request['transaction_hash']
        if Support.present?(declared_hash) && !declared_hash.to_s.casecmp?(expected_hash)
          raise MixinBot::MultisigRequestMismatchError,
                "transaction request #{request_id} transaction_hash mismatch: " \
                "expected #{expected_hash}, got #{declared_hash}"
        end

        expected_hash
      end

      def verify_safe_sign_request!(raw:, request:)
        return unless request.respond_to?(:[])

        request = Support::IndifferentHash.from(request) if request.is_a?(Hash)
        if Support.present?(request['revoked_by'])
          raise MixinBot::MultisigRequestRevokedError,
                "transaction request was revoked by #{request['revoked_by']}"
        end

        expected_hash = safe_multisig_payload_hash(raw, request_id: request['request_id'])
        declared_hash = request['transaction_hash']
        if Support.present?(declared_hash) && !declared_hash.to_s.casecmp?(expected_hash)
          raise MixinBot::MultisigRequestMismatchError,
                "transaction request transaction_hash mismatch: expected #{expected_hash}, got #{declared_hash}"
        end

        returned_raw = request['raw_transaction']
        return if Support.blank?(returned_raw)

        returned_hash = safe_multisig_payload_hash(returned_raw, request_id: request['request_id'])
        return if returned_hash.casecmp?(expected_hash)

        raise MixinBot::MultisigRequestMismatchError,
              "transaction request payload mismatch: expected #{expected_hash}, got #{returned_hash}"
      end
    end
  end
end

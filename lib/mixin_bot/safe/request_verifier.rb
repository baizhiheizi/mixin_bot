# frozen_string_literal: true

module MixinBot
  module Safe
    # Verifies Safe transaction and multisig request responses against the
    # locally built raw transaction before any signing occurs.
    module RequestVerifier
      module_function

      def payload_hash(raw, request_id: nil)
        hex = raw.to_s
        raise MixinBot::MultisigRequestMismatchError, "missing transaction payload for #{request_id}" if Support.blank?(hex)

        MixinBot::Transaction.new(hex:).decode.hash
      rescue MixinBot::Error, ::ArgumentError => e
        raise MixinBot::MultisigRequestMismatchError,
              "invalid transaction payload for #{request_id}: #{e.message}"
      end

      def verify_request!(request, expected_hash: nil, raw: nil, request_id: nil,
                          label: 'multisig request', allow_blank_payload: false, check_request_id: true,
                          require_present: true)
        if request.nil? || (!request.respond_to?(:[]) && !require_present)
          return nil unless require_present

          raise MixinBot::MultisigRequestMismatchError, "missing #{label} #{request_id}"
        end

        normalized = normalize_request(request)
        resolved_id = request_id || normalized['request_id']
        assert_not_revoked!(normalized, label:, request_id: resolved_id)
        verify_request_id!(normalized, request_id:, label:) if check_request_id

        target_hash = expected_hash || payload_hash(raw, request_id: resolved_id)
        assert_declared_hash!(normalized, expected_hash: target_hash, label:, request_id: resolved_id)
        assert_payload_hash!(normalized, expected_hash: target_hash, label:, request_id: resolved_id,
                                         allow_blank: allow_blank_payload)
        target_hash
      end

      def verify_multisig_request!(request, expected_hash:, request_id:)
        verify_request!(request, expected_hash:, request_id:, label: 'multisig request',
                                 allow_blank_payload: false, check_request_id: true)
      end

      def verify_signed_multisig_request!(request, expected_hash:, request_id:)
        verify_request!(request, expected_hash:, request_id:, label: 'signed multisig request',
                                 allow_blank_payload: true, check_request_id: true)
      end

      def verify_transaction_request!(request, raw:, request_id:)
        verify_request!(request, raw:, request_id:, label: 'transaction request',
                                 allow_blank_payload: false, check_request_id: true)
      end

      def verify_sign_request!(raw:, request:)
        return unless request.respond_to?(:[])

        verify_request!(request, raw:, label: 'transaction request',
                                 allow_blank_payload: true, check_request_id: false, require_present: false)
      end

      def normalize_request(request)
        request.is_a?(Hash) ? Support::IndifferentHash.from(request) : request
      end

      def assert_not_revoked!(request, label:, request_id:)
        revoked_by = request['revoked_by']
        return unless Support.present?(revoked_by)

        prefix = request_id ? "#{label} #{request_id}" : label
        raise MixinBot::MultisigRequestRevokedError, "#{prefix} was revoked by #{revoked_by}"
      end

      def verify_request_id!(request, request_id:, label:)
        returned_id = request['request_id']
        return if Support.present?(returned_id) && returned_id.to_s.casecmp?(request_id.to_s)

        raise MixinBot::MultisigRequestMismatchError,
              "#{label} #{request_id} request_id mismatch: expected #{request_id}, got #{returned_id.inspect}"
      end

      def assert_declared_hash!(request, expected_hash:, label:, request_id:)
        declared_hash = request['transaction_hash']
        return unless Support.present?(declared_hash) && !declared_hash.to_s.casecmp?(expected_hash)

        prefix = request_id ? "#{label} #{request_id}" : label
        raise MixinBot::MultisigRequestMismatchError,
              "#{prefix} transaction_hash mismatch: expected #{expected_hash}, got #{declared_hash}"
      end

      def assert_payload_hash!(request, expected_hash:, label:, request_id:, allow_blank:)
        returned_raw = request['raw_transaction']
        return if allow_blank && Support.blank?(returned_raw)

        returned_hash = payload_hash(returned_raw, request_id:)
        return if returned_hash.casecmp?(expected_hash)

        prefix = request_id ? "#{label} #{request_id}" : label
        raise MixinBot::MultisigRequestMismatchError,
              "#{prefix} payload mismatch: expected #{expected_hash}, got #{returned_hash}"
      end
    end
  end
end

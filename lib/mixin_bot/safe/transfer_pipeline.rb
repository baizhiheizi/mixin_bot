# frozen_string_literal: true

module MixinBot
  module Safe
    # Unified Safe transfer pipeline for single-signature, multisig, and collectible transfers.
    module TransferPipeline
      module_function

      def execute_single(api, **kwargs)
        utxos, asset_id = extract_utxos_and_asset!(kwargs)
        raise ArgumentError, 'amount required' if Support.blank?(kwargs[:amount])

        amount = MixinBot.utils.safe_amount(kwargs[:amount]).to_d
        members = extract_members!(kwargs[:members])
        threshold = kwargs[:threshold] || members.length
        request_id = kwargs[:request_id] || kwargs[:trace_id] || SecureRandom.uuid
        memo = kwargs[:memo] || ''

        utxos ||= api.build_utxos(asset_id:, amount:)
        return api.create_safe_multisig_transfer(**kwargs, utxos:) if multisig_utxos?(utxos)

        submit_single(
          api,
          utxos:,
          receivers: [{ members:, threshold:, amount: }],
          request_id:,
          memo:,
          spend_key: kwargs[:spend_key]
        )
      end

      def execute_collectible(api, utxo, **kwargs)
        normalized = Support::IndifferentHash.from(utxo)
        raise MixinBot::ArgumentError, 'not a valid collectible' unless Support.present?(normalized['inscription_hash'])

        members = extract_members!(kwargs[:members])
        threshold = kwargs[:threshold] || members.length
        request_id = kwargs[:request_id] || kwargs[:trace_id] || SecureRandom.uuid
        memo = kwargs[:memo] || ''

        submit_single(
          api,
          utxos: [normalized],
          receivers: [{ members:, threshold:, amount: normalized['amount'] }],
          request_id:,
          memo:,
          spend_key: kwargs[:spend_key]
        )
      end

      def execute_multisig(api, **kwargs)
        utxos = kwargs[:utxos]
        raise ArgumentError, 'utxos must be array' if Support.present?(utxos) && !utxos.is_a?(Array)

        receivers = build_multisig_receivers(kwargs)
        asset_id = Support.present?(utxos) ? utxo_value(utxos.first, 'asset_id') : kwargs[:asset_id]
        raise ArgumentError, 'utxos or asset_id required' if Support.blank?(utxos) && Support.blank?(asset_id)

        request_id = kwargs[:request_id] || kwargs[:trace_id] || SecureRandom.uuid
        utxos ||= api.build_utxos(asset_id:, amount: multisig_input_amount(receivers))
        raw = encode_multisig_tx(api, utxos:, receivers:, request_id:, kwargs:)
        expected_hash = RequestVerifier.payload_hash(raw, request_id:)

        request = extract_multisig_request(api.create_safe_multisig_request(request_id, raw))
        RequestVerifier.verify_multisig_request!(request, expected_hash:, request_id:)
        if request.signed? || multisig_signed_by_member?(api, request)
          request.assert_signed! if require_signed?(kwargs)
          return request
        end

        signed_raw = api.sign_safe_transaction(raw:, utxos:, request:, spend_key: kwargs[:spend_key])
        signed_request = extract_multisig_request(api.sign_safe_multisig_request(request_id, signed_raw))
        RequestVerifier.verify_signed_multisig_request!(signed_request, expected_hash:, request_id:)
        signed_request.assert_signed! if require_signed?(kwargs)
        signed_request
      end

      def submit_single(api, utxos:, receivers:, request_id:, memo:, spend_key:)
        tx = api.build_safe_transaction(
          utxos:,
          receivers:,
          extra: memo,
          trace_id: request_id,
          spend_key:
        )
        raw = MixinBot.utils.encode_raw_transaction(tx)
        requests = api.create_safe_transaction_request(request_id, raw)['data']
        request = requests.is_a?(Array) ? requests.first : requests
        RequestVerifier.verify_transaction_request!(request, raw:, request_id:)

        decoded_key = MixinBot.utils.decode_key(spend_key) || api.config.spend_key
        signed_raw = api.sign_safe_transaction(raw:, utxos:, request:, spend_key: decoded_key)
        api.send_safe_transaction(request_id, signed_raw)
      end

      def extract_utxos_and_asset!(kwargs)
        utxos = kwargs[:utxos]
        raise ArgumentError, 'utxos must be array' if Support.present?(utxos) && !utxos.is_a?(Array)

        asset_id = Support.present?(utxos) ? utxo_value(utxos.first, 'asset_id') : kwargs[:asset_id]
        raise ArgumentError, 'utxos or asset_id required' if Support.blank?(utxos) && Support.blank?(asset_id)

        [utxos, asset_id]
      end

      def extract_members!(raw_members)
        members = [raw_members].flatten.compact
        raise ArgumentError, 'members required' if Support.blank?(members)

        members
      end

      def multisig_utxos?(utxos)
        return false if Support.blank?(utxos)

        Array(utxo_value(utxos.first, 'receivers')).size > 1
      end

      def utxo_value(utxo, key)
        return unless utxo.respond_to?(:[])

        utxo[key] || (utxo.respond_to?(:key?) && utxo.key?(key.to_sym) ? utxo[key.to_sym] : nil)
      end

      def build_multisig_receivers(kwargs)
        if Support.present?(kwargs[:receivers])
          receivers = kwargs[:receivers].is_a?(Hash) ? [kwargs[:receivers]] : kwargs[:receivers]
          raise ArgumentError, 'receivers must be an array' unless receivers.is_a?(Array)

          result = receivers.map do |receiver|
            raise ArgumentError, 'receiver must be a hash' unless receiver.is_a?(Hash)

            Support::IndifferentHash.from(receiver).slice(*%w[members threshold amount destination tag])
          end
          raise ArgumentError, 'receivers required' if result.empty?

          return result
        end

        members = extract_members!(kwargs[:members])
        raise ArgumentError, 'amount required' if Support.blank?(kwargs[:amount])

        [{ members:, threshold: kwargs[:threshold] || members.length, amount: MixinBot.utils.safe_amount(kwargs[:amount]) }]
      end

      def multisig_input_amount(receivers)
        units = receivers.sum { |receiver| MixinBot.utils.safe_amount_units(receiver[:amount]) }
        MixinBot.utils.format_safe_amount(units)
      end

      def encode_multisig_tx(api, utxos:, receivers:, request_id:, kwargs:)
        tx = api.build_safe_transaction(
          utxos:,
          receivers:,
          change_receiver: kwargs[:change_receiver],
          ghosts: kwargs[:ghosts],
          references: kwargs[:references],
          extra: kwargs[:memo] || kwargs[:extra] || '',
          trace_id: request_id,
          spend_key: kwargs[:spend_key]
        )
        MixinBot.utils.encode_raw_transaction(tx)
      end

      def require_signed?(kwargs)
        %i[require_signed require_threshold assert_signed assert_threshold].any? { |key| kwargs[key] }
      end

      def multisig_signed_by_member?(api, request)
        member_id = api.config.app_id.to_s
        return false if Support.blank?(member_id)

        Array(request['signers']).any? { |signer| signer.to_s.casecmp?(member_id) }
      end

      def extract_multisig_request(response)
        return unless response

        data = response['data'] if response.respond_to?(:[])
        if data.nil? && (response.is_a?(MixinBot::Models::SafeMultisigRequest) || response.is_a?(Hash))
          data = response.is_a?(MixinBot::Models::SafeMultisigRequest) ? response.to_h : response
        end

        item = data.is_a?(Array) ? data.first : data
        item = item.to_h if item.is_a?(MixinBot::Models::ApiEnvelope)
        return unless item.is_a?(Hash)

        MixinBot::Models::SafeMultisigRequest.new(Support::IndifferentHash.from(item))
      end
    end
  end
end

# frozen_string_literal: true

module MixinBot
  class API
    module Inscription
      def collection(hash)
        path = "/safe/inscriptions/collections/#{hash}"

        client.get path
      end

      def collectible(hash)
        path = "/safe/inscriptions/items/#{hash}"

        client.get path
      end

      def collection_collectibles(hash, offset: 0)
        path = "/safe/inscriptions/collections/#{hash}/items"

        client.get path, offset:
      end

      def collectibles(members: [], access_token: nil, state: :unspent)
        unspent_outputs = safe_outputs(state:, members:, access_token:)['data']
        unspent_outputs.select { |output| Support.present?(output['inscription_hash']) }
      end

      def create_collectible_transfer(utxo, **kwargs)
        # verify collectible
        utxo = Support::IndifferentHash.from(utxo)
        raise MixinBot::ArgumentError, 'not a valid collectible' unless Support.present?(utxo['inscription_hash'])

        # verify members
        members = [kwargs[:members]].flatten.compact
        raise ArgumentError, 'members required' if Support.blank?(members)

        threshold = kwargs[:threshold] || members.length
        request_id = kwargs[:request_id] || kwargs[:trace_id] || SecureRandom.uuid

        memo = kwargs[:memo] || ''

        # build transaction
        tx = build_safe_transaction(
          utxos: [utxo],
          receivers: [{
            members:,
            threshold:,
            amount: utxo['amount']
          }],
          extra: memo,
          trace_id: request_id,
          spend_key: kwargs[:spend_key]
        )

        # encode transaction
        raw = MixinBot.utils.encode_raw_transaction tx

        # verify transaction
        requests = create_safe_transaction_request(request_id, raw)['data']
        request = requests.is_a?(Array) ? requests.first : requests
        verify_safe_transaction_request!(request, raw:, request_id:)

        # sign transaction
        spend_key = MixinBot.utils.decode_key(kwargs[:spend_key]) || config.spend_key
        signed_raw = sign_safe_transaction(
          raw:,
          utxos: [utxo],
          request:,
          spend_key:
        )

        # submit transaction
        send_safe_transaction(
          request_id,
          signed_raw
        )
      end
    end
  end
end

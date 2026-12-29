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

      def create_collectible_transfer(utxo, **)
        Safe::TransferPipeline.execute_collectible(self, utxo, **)
      end
    end
  end
end

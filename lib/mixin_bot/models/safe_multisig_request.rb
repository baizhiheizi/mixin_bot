# frozen_string_literal: true

module MixinBot
  module Models
    ##
    # Safe multisig request (+/safe/multisigs+).
    #
    class SafeMultisigRequest < ApiEnvelope
      ##
      # Whether the request has been revoked.
      #
      def revoked?
        Support.present?(request_value('revoked_by'))
      end

      ##
      # Whether the request is not revoked and has reached +senders_threshold+.
      #
      def signed?
        return false if revoked?

        threshold = request_value('senders_threshold').to_i
        threshold.positive? && Array(request_value('signers')).size >= threshold
      end

      ##
      # Returns +self+ when signed, otherwise raises
      # {MixinBot::MultisigSigningIncompleteError}.
      #
      def assert_signed!
        return self if signed?

        raise MixinBot::MultisigSigningIncompleteError,
              "multisig request #{request_value('request_id')} is not signed to threshold"
      end

      private

      def request_value(key)
        value = self[key]
        return value unless value.nil?

        inner = __getobj__
        inner.respond_to?(:[]) ? inner[key.to_sym] : nil
      end
    end
  end
end

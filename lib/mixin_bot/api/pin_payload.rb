# frozen_string_literal: true

module MixinBot
  class API
    ##
    # Shared helpers for legacy 6-digit PIN vs TIP (+pin_base64+) payloads.
    #
    module PinPayload
      private

      ##
      # @return [Hash] either +{ pin: ... }+ or +{ pin_base64: ... }+
      #
      def tip_or_legacy_pin_payload(pin, tip_action, *tip_params)
        MixinBot::Pin::Cipher.tip_or_legacy_payload(config, pin, tip_action, *tip_params)
      end
    end
  end
end

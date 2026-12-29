# frozen_string_literal: true

module MixinBot
  module Pin
    # Shared PIN and TIP signing/encryption service decoupling API::Pin, API::Tip,
    # and API::PinPayload with zero cross-module cycles.
    module Cipher
      TIP_ACTIONS = %w[
        TIP:VERIFY:
        TIP:KEY:GEN:
        TIP:USER:DEACTIVATE:
        TIP:EMERGENCY:CONTACT:CREATE:
        TIP:EMERGENCY:CONTACT:READ:
        TIP:EMERGENCY:CONTACT:REMOVE:
        TIP:PHONE:NUMBER:UPDATE:
        TIP:MULTISIG:REQUEST:SIGN:
        TIP:MULTISIG:REQUEST:UNLOCK:
        TIP:COLLECTIBLE:REQUEST:SIGN:
        TIP:COLLECTIBLE:REQUEST:UNLOCK:
        TIP:TRANSFER:CREATE:
        TIP:WITHDRAW:
        TIP:WITHDRAWAL:CREATE:
        TIP:RAW:TRANSACTION:CREATE:
        TIP:ADDRESS:ADD:
        TIP:ADDRESS:REMOVE:
        TIP:OAUTH:APPROVE:
        TIP:PROVISIONING:UPDATE:
        TIP:APP:OWNERSHIP:TRANSFER:
        SEQUENCER:REGISTER:
      ].freeze

      module_function

      def generate_shared_key(config)
        if config.server_public_key.size == 32
          MixinBot.utils.x25519(
            config.session_private_key_curve25519,
            config.server_public_key_curve25519
          )
        else
          OpenSSL::PKey::RSA.new(config.session_private_key).decrypt(
            config.server_public_key,
            'rsa_padding_mode' => 'oaep',
            'rsa_oaep_md' => 'sha256',
            'rsa_mgf1_md' => 'sha256',
            'oaep-label' => config.session_id.to_s
          )
        end
      end

      def encrypt_pin(config, pin, iterator: nil, shared_key: nil)
        key = Support.presence(shared_key) || generate_shared_key(config)
        MixinBot.utils.encrypt_pin(pin, iterator:, shared_key: key)
      end

      def decrypt_pin(config, msg)
        MixinBot.utils.decrypt_pin(msg, shared_key: generate_shared_key(config))
      end

      def encrypt_tip_pin(config, pin, action, *params, iterator: nil, is_spend_private_sum: false)
        raise ArgumentError, 'invalid action' unless TIP_ACTIONS.include?(action)

        pin_key = MixinBot.utils.decode_key(pin)
        raise ArgumentError, 'invalid pin key' if Support.blank?(pin_key)

        msg = action + params.join
        msg = ::Digest::SHA256.digest(msg) unless action == 'TIP:VERIFY:'
        signature = sign_tip_message(pin_key, msg, is_spend_private_sum:)
        encrypt_pin(config, signature, iterator:)
      end

      def tip_or_legacy_payload(config, pin, tip_action, *tip_params)
        raise ArgumentError, 'pin is required' if Support.blank?(pin)

        if pin.to_s.length > 6
          { pin_base64: encrypt_tip_pin(config, pin, tip_action, *tip_params) }
        else
          { pin: encrypt_pin(config, pin) }
        end
      end

      def sign_tip_message(pin_key, msg, is_spend_private_sum:)
        if is_spend_private_sum
          unless pin_key.bytesize == 32 && pin_key == MixinBot.utils.scalar_from_bytes(pin_key).to_bytes(256)
            raise ArgumentError, 'invalid canonical spend private key'
          end

          public_key = MixinBot.utils.shared_public_key(pin_key)
          MixinBot.utils.sign_transaction_hash(msg, key: pin_key, public_key:)
        else
          signing_key = pin_key.bytesize == 32 ? MixinBot.utils.ed25519_keypair(pin_key).last : pin_key
          raise ArgumentError, 'invalid pin key' unless signing_key.bytesize == 64

          MixinBot.utils.ed25519_sign(msg, signing_key)
        end
      end
    end
  end
end

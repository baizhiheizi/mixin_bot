# frozen_string_literal: true

require 'bigdecimal'

module MixinBot
  class API
    module Tip
      TIP_ACTIONS = %w[
        TIP:VERIFY:
        TIP:ADDRESS:ADD:
        TIP:ADDRESS:REMOVE:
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
        TIP:TRANSACTION:CREATE:
        TIP:OAUTH:APPROVE:
        TIP:PROVISIONING:UPDATE:
        TIP:APP:OWNERSHIP:TRANSFER:
        SEQUENCER:REGISTER:
      ].freeze

      def encrypt_tip_pin(pin, action, *params, iterator: nil, is_spend_private_sum: false)
        raise ArgumentError, 'invalid action' unless TIP_ACTIONS.include? action

        pin_key = MixinBot.utils.decode_key pin
        raise ArgumentError, 'invalid pin key' if Support.blank?(pin_key)

        msg = action + params.join

        msg = Digest::SHA256.digest(msg) unless action == 'TIP:VERIFY:'

        signature =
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

        encrypt_pin signature, iterator:
      end

      def get_tip_node(path, request_id: nil, access_token: nil)
        url = format('/external/tip/%<path>s', path:)
        if Support.present?(request_id)
          client.fetch_get url, access_token: access_token || ''
        else
          client.get url, access_token: access_token || ''
        end
      end
      alias get_tip_node_by_path get_tip_node

      # Mirrors Go TIPMigrateBody(pub ed25519.PublicKey): returns the hex string
      # of pub || uint64_be(1). Accepts either a 32-byte public key or its hex.
      def tip_migrate_body(public_key)
        pub =
          if public_key.is_a?(String) && public_key.match?(/\A\h{64}\z/)
            [public_key].pack('H*')
          elsif public_key.is_a?(String) && public_key.bytesize == 32
            public_key.b
          else
            raise ArgumentError, 'invalid public key'
          end

        (pub + [1].pack('Q>')).unpack1('H*')
      end

      def tip_body_for_verify(timestamp = nil)
        if timestamp.nil?
          now = Time.now
          timestamp = (now.to_i * 1_000_000_000) + now.nsec
        end

        format('TIP:VERIFY:%032d', timestamp)
      end

      def tip_body_for_raw_transaction_create(asset_id, opponent_key, opponent_receivers, opponent_threshold, amount,
                                              trace_id, memo)
        receivers = Array(opponent_receivers).join
        tip_body(format(
                   'TIP:TRANSACTION:CREATE:%<asset_id>s%<opponent_key>s%<receivers>s%<opponent_threshold>s%<amount>s%<trace_id>s%<memo>s',
                   asset_id:, opponent_key:, receivers:, opponent_threshold:,
                   amount: tip_decimal_string(amount), trace_id:, memo:
                 ))
      end

      def tip_body_for_withdrawal_create(address_id, amount, fee, trace_id, memo)
        tip_body(format(
                   'TIP:WITHDRAWAL:CREATE:%<address_id>s%<amount>s%<fee>s%<trace_id>s%<memo>s',
                   address_id:, amount: tip_decimal_string(amount), fee: tip_decimal_string(fee),
                   trace_id:, memo:
                 ))
      end

      def tip_body_for_transfer(asset_id, counter_user_id, amount, trace_id, memo)
        tip_body(format(
                   'TIP:TRANSFER:CREATE:%<asset_id>s%<counter_user_id>s%<amount>s%<trace_id>s%<memo>s',
                   asset_id:, counter_user_id:, amount: tip_decimal_string(amount), trace_id:, memo:
                 ))
      end

      def tip_body_for_phone_number_update(verification_id, code)
        tip_body(format('TIP:PHONE:NUMBER:UPDATE:%<verification_id>s%<code>s', verification_id:, code:))
      end

      def tip_body_for_emergency_contact_create(verification_id, code)
        tip_body(format('TIP:EMERGENCY:CONTACT:CREATE:%<verification_id>s%<code>s', verification_id:, code:))
      end

      def tip_body_for_address_add(asset_id, public_key, key_tag, name)
        tip_body(format(
                   'TIP:ADDRESS:ADD:%<asset_id>s%<public_key>s%<key_tag>s%<name>s',
                   asset_id:, public_key:, key_tag:, name:
                 ))
      end

      def tip_body_for_provisioning_update(device_id, secret)
        tip_body(format('TIP:PROVISIONING:UPDATE:%<device_id>s%<secret>s', device_id:, secret:))
      end

      def tip_body_for_ownership_transfer(user_id)
        tip_body(format('TIP:APP:OWNERSHIP:TRANSFER:%<user_id>s', user_id:))
      end

      def tip_body_for_sequencer_register(user_id, public_key)
        tip_body(format('SEQUENCER:REGISTER:%<user_id>s%<public_key>s', user_id:, public_key:))
      end

      def tip_body(str)
        Digest::SHA256.digest(str.to_s)
      end

      private

      # Go number.Decimal.Persist(): canonical decimal with no trailing zeros,
      # rounded to 32 decimal places.
      def tip_decimal_string(amount)
        value = BigDecimal(amount.to_s, exception: false)
        raise ArgumentError, "invalid amount #{amount.inspect}" unless value&.finite?

        value = value.round(32, BigDecimal::ROUND_HALF_UP)
        formatted = value.to_s('F')
        formatted = formatted.sub(/0+\z/, '').sub(/\.\z/, '') if formatted.include?('.')
        formatted == '-0' ? '0' : formatted
      end
    end
  end
end

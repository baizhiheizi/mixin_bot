# frozen_string_literal: true

module MixinBot
  module Crypto
    # AES-256-CBC PIN encryption/decryption and TIP public key derivation.
    module Pin
      PIN_ITERATOR_LOCK = Mutex.new
      private_constant :PIN_ITERATOR_LOCK

      # Decrypts an encrypted PIN payload (used primarily by tests).
      def decrypt_pin(msg, shared_key:)
        raw = Support::Base64.urlsafe_decode64(msg)
        cipher = OpenSSL::Cipher.new('AES-256-CBC').decrypt
        cipher.iv = raw.byteslice(0, 16)
        cipher.key = shared_key
        cipher.update(raw.byteslice(16..)) + cipher.final
      end

      def encrypt_pin(pin, **kwargs)
        bytes = pin_bytes(pin)
        shared_key = kwargs[:shared_key]
        raise ArgumentError, 'shared_key is required' if Support.blank?(shared_key)
        raise ArgumentError, 'pin is required' if Support.blank?(bytes)

        now = Time.now
        iterator = resolve_pin_iterator(kwargs[:iterator], now)
        plaintext = bytes.b + [now.to_i, iterator].pack('Q<2')
        aes = OpenSSL::Cipher.new('AES-256-CBC').encrypt
        aes.key = shared_key
        iv = aes.random_iv
        aes.iv = iv
        Support::Base64.urlsafe_encode64(iv + aes.update(plaintext) + aes.final, padding: false)
      end

      def tip_public_key(key, counter: 0)
        raise ArgumentError, 'invalid key' if key.size < 32

        (key.byteslice(0, 32).b + MixinBot::Utils.pack_uint64(counter + 1)).unpack1('H*')
      end

      private

      def resolve_pin_iterator(iterator, now)
        resolved = iterator || PIN_ITERATOR_LOCK.synchronize do
          @pin_iterator = [((now.to_i * 1_000_000_000) + now.nsec), @pin_iterator.to_i + 1].max
        end
        raise ArgumentError, 'invalid PIN iterator' unless resolved.is_a?(Integer) && resolved.between?(1, (1 << 64) - 1)

        resolved
      end

      def pin_bytes(pin)
        return MixinBot.utils.decode_key(pin) unless pin.is_a?(String)

        if pin.length == 6
          raise ArgumentError, 'legacy PIN must contain six digits' unless pin.match?(/\A[0-9]{6}\z/)

          return pin
        end

        return pin if pin.encoding == Encoding::BINARY && [32, 40, 64].include?(pin.bytesize)
        return [pin].pack('H*') if pin.bytesize.even? && pin.match?(/\A\h+\z/)

        MixinBot.utils.decode_key(pin)
      end
    end
  end
end

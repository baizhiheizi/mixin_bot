# frozen_string_literal: true

module MixinBot
  module Crypto
    # Ed25519 and Curve25519/X25519 primitives via libsodium with pure-Ruby fallback.
    module Ed25519
      def generate_ed25519_key
        public_key, signing_key = ed25519_keypair

        {
          private_key: Support::Base64.urlsafe_encode64(signing_key, padding: false),
          public_key: Support::Base64.urlsafe_encode64(public_key, padding: false)
        }
      end

      def generate_rsa_key
        rsa_key = OpenSSL::PKey::RSA.new 1024
        {
          private_key: rsa_key.to_pem,
          public_key: rsa_key.public_key.to_pem
        }
      end

      def ed25519_keypair(seed = nil)
        seed ||= SecureRandom.random_bytes(32)
        MixinBot::Utils::Sodium.ed25519_keypair(seed) || MixinBot::Utils::Ed25519Fallback.ed25519_keypair(seed)
      end

      def ed25519_sign(message, signing_key)
        MixinBot::Utils::Sodium.ed25519_sign(message, signing_key) ||
          MixinBot::Utils::Ed25519Fallback.ed25519_sign(message, signing_key)
      end

      def ed25519_pk_to_curve25519(public_key)
        MixinBot::Utils::Sodium.ed25519_pk_to_curve25519(public_key) ||
          MixinBot::Utils::Ed25519Fallback.pk_to_curve25519(public_key)
      end

      def ed25519_sk_to_curve25519(signing_key)
        MixinBot::Utils::Sodium.ed25519_sk_to_curve25519(signing_key) ||
          MixinBot::Utils::Ed25519Fallback.sk_to_curve25519(signing_key)
      end

      def ed25519_secret_to_curve25519(seed)
        MixinBot::Utils::Ed25519Fallback.secret_to_curve25519(seed)
      end

      def x25519(scalar, point)
        MixinBot::Utils::Sodium.x25519(scalar, point) || MixinBot::Utils::Ed25519Fallback.x25519(scalar, point)
      end

      def message_shared_key(scalar, point)
        raise ArgumentError, 'invalid Curve25519 public key' unless point.bytesize == 32

        # RFC 7748 masks the high bit of u, as the Go X25519 implementation does.
        high = point.getbyte(31)
        point = point.dup.tap { |bytes| bytes.setbyte(31, high & 127) } if high >= 128
        x25519(scalar, point)
      end

      def shared_public_key(key)
        ed25519_base_mult(scalar_from_bytes(key[...64]).x)
      end

      def scalar_from_bytes(raw)
        MixinBot::Utils::Scalar.from_bytes(raw)
      end

      def sign(msg, key:)
        sign_transaction_hash(MixinBot::Crypto::Blake3.digest(msg), key:, public_key: shared_public_key(key))
      end

      def sign_transaction_hash(msg, key:, public_key:)
        y_scalar = scalar_from_bytes(key)
        key_digest = ::Digest::SHA512.digest(key)
        msg_digest = ::Digest::SHA512.digest(key_digest[-32...] + msg)
        z_scalar = scalar_from_bytes(msg_digest[...64])
        r_point = ed25519_base_mult(z_scalar.x)
        hram_digest = ::Digest::SHA512.digest(r_point + public_key + msg)
        x_scalar = scalar_from_bytes(hram_digest[...64])
        s_scalar = (x_scalar * y_scalar) + z_scalar

        r_point + s_scalar.to_bytes(256)
      end

      def valid_xin_point?(encoded)
        return MixinBot::Utils::Sodium.ed25519_point?(encoded) if MixinBot::Utils::Sodium::CORE

        MixinBot::Utils::Ed25519Fallback.valid_point?(encoded)
      end

      def multiply_keys(public_key:, private_key:)
        scalar = scalar_from_bytes(private_key).x
        product = MixinBot::Utils::Sodium.ed25519_point_mult(public_key, scalar)
        return product if product

        MixinBot::Utils::Ed25519Fallback.point_mult(public_key, scalar)
      end

      private

      def ed25519_base_mult(scalar)
        MixinBot::Utils::Sodium.ed25519_base_mult(scalar) || MixinBot::Utils::Ed25519Fallback.base_mult(scalar)
      end
    end
  end
end

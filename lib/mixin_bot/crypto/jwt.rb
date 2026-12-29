# frozen_string_literal: true

module MixinBot
  module Crypto
    # JWT signing (EdDSA via libsodium/Ed25519Fallback, RS512 via OpenSSL) and PKCE helpers.
    module JWT
      ED25519_JWT_HEADER = Support::Base64.urlsafe_encode64('{"alg":"EdDSA","typ":"JWT"}', padding: false).freeze
      RS512_JWT_HEADER = Support::Base64.urlsafe_encode64('{"alg":"RS512","typ":"JWT"}', padding: false).freeze

      def access_token(method, uri, body = '', **kwargs)
        payload = build_access_token_payload(method, uri, body, **kwargs)
        private_key = kwargs[:private_key] || MixinBot.config.session_private_key
        sign_jwt_payload(payload, private_key)
      end

      def oauth_access_token(method, uri, body = '', **kwargs)
        authorization_id = kwargs[:authorization_id]
        raise ArgumentError, 'authorization_id is required' if Support.blank?(authorization_id)

        payload = build_oauth_token_payload(method, uri, body, authorization_id:, **kwargs)
        private_key = kwargs[:private_key] || MixinBot.config.session_private_key
        sign_jwt_payload(payload, private_key)
      end

      def ed25519_jwt(payload, signing_key)
        claims = encoded_jwt_claims(payload)
        signing_input = "#{ED25519_JWT_HEADER}.#{claims}"
        signature = MixinBot::Utils::Sodium.ed25519_sign(signing_input, signing_key)
        return unless signature

        "#{signing_input}.#{Support::Base64.urlsafe_encode64(signature, padding: false)}"
      end

      def rsa_jwt(payload, private_key)
        rsa_key = OpenSSL::PKey.read(private_key)
        raise ConfigurationNotValidError, 'RS512 JWT signing requires an RSA private key' unless rsa_key.is_a?(OpenSSL::PKey::RSA)

        signing_input = "#{RS512_JWT_HEADER}.#{encoded_jwt_claims(payload)}"
        signature = rsa_key.sign(OpenSSL::Digest.new('SHA512'), signing_input)
        "#{signing_input}.#{Support::Base64.urlsafe_encode64(signature, padding: false)}"
      end

      def oauth_code_challenge(verifier)
        Support::Base64.urlsafe_encode64(::Digest::SHA256.digest(verifier), padding: false)
      end

      private

      def build_access_token_payload(method, uri, body, **kwargs)
        now = Time.now.utc
        {
          uid: kwargs[:app_id] || MixinBot.config.app_id,
          sid: kwargs[:session_id] || MixinBot.config.session_id,
          iat: now.to_i,
          exp: (now + (kwargs[:exp_in] || 300)).to_i,
          jti: Support.presence(kwargs[:request_id]) || SecureRandom.uuid,
          sig: ::Digest::SHA256.hexdigest(method + uri + body.to_s),
          scp: kwargs[:scp] || 'FULL'
        }
      end

      def build_oauth_token_payload(method, uri, body, authorization_id:, **kwargs)
        now = Time.now.utc
        {
          iss: kwargs[:app_id] || MixinBot.config.app_id,
          aid: authorization_id,
          iat: now.to_i,
          exp: (now + (kwargs[:exp_in] || 300)).to_i,
          jti: Support.presence(kwargs[:request_id]) || SecureRandom.uuid,
          sig: ::Digest::SHA256.hexdigest(method + uri + body.to_s),
          scp: kwargs[:scp] || kwargs[:scope] || 'FULL'
        }
      end

      def encoded_jwt_claims(payload)
        Support::Base64.urlsafe_encode64(JSON.generate(payload.sort.to_h), padding: false)
      end

      def sign_jwt_payload(payload, private_key)
        raise ConfigurationNotValidError, 'private_key is required' if Support.blank?(private_key)
        return rsa_jwt(payload, private_key) unless private_key.size == 64

        ed25519_jwt(payload, private_key) || sign_ed25519_jwt_fallback(payload, private_key)
      end

      def sign_ed25519_jwt_fallback(payload, private_key)
        signing_input = "#{ED25519_JWT_HEADER}.#{encoded_jwt_claims(payload)}"
        signature = MixinBot::Utils::Ed25519Fallback.ed25519_sign(signing_input, private_key)
        "#{signing_input}.#{Support::Base64.urlsafe_encode64(signature, padding: false)}"
      end
    end
  end
end

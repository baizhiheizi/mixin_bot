# frozen_string_literal: true

module MixinBot
  module Utils
    ##
    # Cryptographic utility methods for Mixin Network operations.
    #
    # This module provides essential cryptographic functions including:
    # - JWT token generation for API authentication
    # - Ed25519 and RSA key generation
    # - PIN encryption/decryption
    # - Transaction signing
    # - UUID generation and derivation
    # - Ghost key derivation for Safe API
    #
    # == Key Types
    #
    # Mixin Network uses several types of cryptographic keys:
    #
    # [Session Key] Ed25519 or RSA key for API authentication
    # [Spend Key] Ed25519 key for signing transactions (Safe API)
    # [View Key] Ed25519 key for viewing transactions
    # [PIN Key] For legacy PIN operations
    #
    # == Signature Algorithm
    #
    # Safe API uses Ed25519 with Blake3 hashing for transaction signing.
    # This provides quantum-resistant security with compact signatures.
    #
    module Crypto
      ##
      # Generates a JWT access token for API authentication.
      #
      # Creates a signed JWT token containing request details and credentials.
      # The token is used in the Authorization header for API requests.
      #
      # Token payload includes:
      # - uid: user/bot ID
      # - sid: session ID
      # - iat: issued at timestamp
      # - exp: expiration timestamp
      # - jti: unique token ID
      # - sig: SHA-256 hash of request (method + uri + body)
      # - scp: scope (usually 'FULL')
      #
      # @param method [String] HTTP method (GET, POST, etc.)
      # @param uri [String] request URI path
      # @param body [String] request body (empty for GET)
      # @param kwargs [Hash] additional options
      # @option kwargs [Integer] :exp_in (300) token lifetime in seconds
      # @option kwargs [String] :scp ('FULL') token scope
      # @option kwargs [String] :app_id bot application ID
      # @option kwargs [String] :session_id session ID
      # @option kwargs [String] :private_key session private key
      #
      # @return [String] JWT token
      #
      # @raise [ConfigurationNotValidError] if private_key is missing
      #
      # @example
      #   token = MixinBot.utils.access_token('GET', '/me', '')
      #   # Use in request: Authorization: Bearer #{token}
      #
      def access_token(method, uri, body = '', **kwargs)
        sig = Digest::SHA256.hexdigest(method + uri + body.to_s)
        iat = Time.now.utc.to_i
        # Mixin API rejects JWT tokens with a validity longer than 5 minutes.
        exp = (Time.now.utc + (kwargs[:exp_in] || 300)).to_i
        scp = kwargs[:scp] || 'FULL'
        jti = SecureRandom.uuid
        uid = kwargs[:app_id] || MixinBot.config.app_id
        sid = kwargs[:session_id] || MixinBot.config.session_id
        private_key = kwargs[:private_key] || MixinBot.config.session_private_key

        payload = {
          uid:,
          sid:,
          iat:,
          exp:,
          jti:,
          sig:,
          scp:
        }

        if private_key.blank?
          raise ConfigurationNotValidError, 'private_key is required'
        elsif private_key.size == 64
          ed25519_jwt(payload, private_key) || begin
            jwk = JOSE::JWK.from_okp [:Ed25519, private_key]
            jws = JOSE::JWS.from({ 'alg' => 'EdDSA' })
            JOSE::JWT.sign(jwk, jws, JOSE::JWT.from(payload)).compact
          end
        else
          jwk = JOSE::JWK.from_pem private_key
          jws = JOSE::JWS.from({ 'alg' => 'RS512' })
          jwt = JOSE::JWT.from payload
          JOSE::JWT.sign(jwk, jws, jwt).compact
        end
      end

      ##
      # The compact JWS that JOSE::JWT.sign produced for an Ed25519 key, signed
      # through libsodium instead: JOSE's protected header (it adds +typ+),
      # the claims sorted by name, and the Ed25519 signature over
      # <tt>header.claims</tt>. Byte for byte what the JOSE call returned, for
      # the same payload and key.
      #
      # @param payload [Hash] the JWT claims
      # @param signing_key [String] 64-byte Ed25519 signing key
      # @return [String, nil] the token, or nil for a key libsodium does not sign with
      #
      ED25519_JWT_HEADER = Base64.urlsafe_encode64('{"alg":"EdDSA","typ":"JWT"}', padding: false).freeze

      def ed25519_jwt(payload, signing_key)
        claims = Base64.urlsafe_encode64(JSON.generate(payload.sort.to_h), padding: false)
        signing_input = "#{ED25519_JWT_HEADER}.#{claims}"
        # libsodium only, so that a key it does not sign with leaves the token
        # to the JOSE path instead of raising here
        signature = Sodium.ed25519_sign(signing_input, signing_key)
        return unless signature

        "#{signing_input}.#{Base64.urlsafe_encode64(signature, padding: false)}"
      end

      ##
      # Derives an OAuth PKCE code challenge (S256) from a code verifier:
      # base64url(SHA-256(verifier)) without padding.
      #
      # @param verifier [String] the PKCE code verifier
      # @return [String] the code challenge
      #
      # @example
      #   MixinBot.utils.oauth_code_challenge(verifier)
      #
      def oauth_code_challenge(verifier)
        Base64.urlsafe_encode64 Digest::SHA256.digest(verifier), padding: false
      end

      ##
      # Generates a new Ed25519 keypair.
      #
      # Ed25519 is the recommended key type for Mixin Network.
      # It provides strong security with compact keys and signatures.
      #
      # @return [Hash] hash containing :private_key and :public_key (Base64-encoded)
      #
      # @example
      #   keys = MixinBot.utils.generate_ed25519_key
      #   puts "Private: #{keys[:private_key]}"
      #   puts "Public: #{keys[:public_key]}"
      #
      def generate_ed25519_key
        public_key, signing_key = ed25519_keypair

        {
          private_key: Base64.urlsafe_encode64(signing_key, padding: false),
          public_key: Base64.urlsafe_encode64(public_key, padding: false)
        }
      end

      ##
      # Generates a new RSA keypair.
      #
      # RSA keys are supported for backward compatibility but
      # Ed25519 is recommended for new applications.
      #
      # @return [Hash] hash containing :private_key and :public_key (PEM format)
      #
      # @example
      #   keys = MixinBot.utils.generate_rsa_key
      #   puts keys[:private_key]
      #
      def generate_rsa_key
        rsa_key = OpenSSL::PKey::RSA.new 1024
        {
          private_key: rsa_key.to_pem,
          public_key: rsa_key.public_key.to_pem
        }
      end

      ##
      # Derives the Ed25519 public key of a 32-byte seed.
      #
      # Used internally for configuration and ghost key generation.
      #
      # @param seed [String] 32-byte seed; omitted for a random one
      # @return [Array(String, String)] public key and 64-byte signing key (seed + public key)
      # @raise [ArgumentError] if +seed+ is given and not 32 bytes
      #
      def ed25519_keypair(seed = nil)
        seed ||= SecureRandom.random_bytes(32)
        Sodium.ed25519_keypair(seed) || JOSE::JWA::Ed25519.keypair(seed)
      end

      ##
      # Signs a message with a 64-byte Ed25519 signing key.
      #
      # @param message [String] the message
      # @param signing_key [String] 64-byte signing key
      # @return [String] 64-byte signature
      # @raise [ArgumentError] if +signing_key+ is not 64 bytes
      #
      def ed25519_sign(message, signing_key)
        Sodium.ed25519_sign(message, signing_key) || JOSE::JWA::Ed25519.sign(message, signing_key)
      end

      ##
      # The Curve25519 public key of an Ed25519 public key.
      #
      # @param public_key [String] 32-byte Ed25519 public key
      # @return [String] 32-byte Curve25519 public key
      # @raise [ArgumentError] if +public_key+ is not a valid point
      #
      def ed25519_pk_to_curve25519(public_key)
        Sodium.ed25519_pk_to_curve25519(public_key) || JOSE::JWA::Ed25519.pk_to_curve25519(public_key)
      end

      ##
      # Curve25519 shared secret (X25519).
      #
      # @param scalar [String] 32-byte Curve25519 private key
      # @param point [String] 32-byte Curve25519 public key
      # @return [String] 32-byte shared secret
      # @raise [ArgumentError] if either argument is not 32 bytes
      #
      def x25519(scalar, point)
        Sodium.x25519(scalar, point) || JOSE::JWA::X25519.shared_secret(point, scalar)
      end

      ##
      # Derives a public key from a private key.
      #
      # Used internally for cryptographic operations.
      #
      # @param key [String] the private key (64 bytes)
      # @return [String] the derived public key
      #
      def shared_public_key(key)
        ed25519_base_mult scalar_from_bytes(key[...64]).x.to_i
      end

      ##
      # Converts raw bytes to a scalar for Ed25519 operations.
      #
      # Used internally for cryptographic calculations.
      #
      # @param raw [String] raw bytes
      # @return [JOSE::JWA::FieldElement] the scalar value
      #
      def scalar_from_bytes(raw)
        JOSE::JWA::FieldElement.new(
          # https://github.com/potatosalad/ruby-jose/blob/e1be589b889f1e59ac233a5d19a3fa13f1e4b8a0/lib/jose/jwa/x25519.rb#L122C14-L122C48
          OpenSSL::BN.new(raw.reverse, 2),
          JOSE::JWA::Edwards25519Point::L
        )
      end

      def sign(msg, key:)
        msg = Digest::Blake3.digest msg

        pub = shared_public_key key

        y_scalar = scalar_from_bytes key

        key_digest = Digest::SHA512.digest key
        msg_digest = Digest::SHA512.digest(key_digest[-32...] + msg)

        z_scalar = scalar_from_bytes msg_digest[...64]

        r_point = ed25519_base_mult z_scalar.x.to_i

        hram_digest = Digest::SHA512.digest(r_point + pub + msg)

        x_scalar = scalar_from_bytes hram_digest[...64]

        s_scalar = (x_scalar * y_scalar) + z_scalar

        r_point + s_scalar.to_bytes(32).ljust(32, "\x00")
      end

      def generate_unique_uuid(uuid1, uuid2)
        md5 = Digest::MD5.new
        md5 << [uuid1, uuid2].min
        md5 << [uuid1, uuid2].max
        digest = md5.digest
        digest6 = ((digest[6].ord & 0x0f) | 0x30).chr
        digest8 = ((digest[8].ord & 0x3f) | 0x80).chr
        cipher = digest[0...6] + digest6 + digest[7] + digest8 + digest[9..]

        MixinBot::UUID.new(raw: cipher).unpacked
      end

      ##
      # Generates a unique UUID from multiple UUIDs.
      #
      # Creates a deterministic UUID by combining multiple UUIDs.
      # The result is always the same for the same set of input UUIDs,
      # regardless of order (after sorting).
      #
      # This is used for:
      # - Creating conversation IDs
      # - Generating multisig addresses
      # - Creating deterministic identifiers
      #
      # @param uuids [Array<String>] array of UUIDs to combine
      # @return [String] the unique combined UUID
      #
      # @example
      #   uuid = MixinBot.utils.unique_uuid(
      #     'user1-uuid',
      #     'user2-uuid',
      #     'user3-uuid'
      #   )
      #   puts uuid  # Always the same for these inputs
      #
      def unique_uuid(*uuids)
        uuids = uuids.flatten.compact.sort
        r = uuids.first
        uuids.each_with_index do |uuid, i|
          r = generate_unique_uuid(r, uuid) if i.positive?
        end

        r
      end

      ##
      # Generates a group conversation ID.
      #
      # Creates a deterministic conversation ID for a group based on:
      # - Owner ID
      # - Group name
      # - Participant IDs
      # - Random ID (optional, for creating different groups with same members)
      #
      # @param user_ids [Array<String>] array of participant user IDs
      # @param name [String] the group name
      # @param owner_id [String] the group owner's user ID
      # @param random_id [String, nil] optional random ID for uniqueness
      # @return [String] the conversation UUID
      #
      # @example
      #   conv_id = MixinBot.utils.generate_group_conversation_id(
      #     user_ids: ['user1', 'user2', 'user3'],
      #     name: 'My Group',
      #     owner_id: 'owner-id'
      #   )
      #
      def generate_group_conversation_id(user_ids:, name:, owner_id:, random_id: nil)
        random_id ||= SecureRandom.uuid

        # Start with owner_id and group name
        gid = unique_uuid(owner_id, name)

        # Combine with random_id
        gid = unique_uuid(gid, random_id)

        # Sort participants and combine with each one
        sorted_participants = user_ids.sort
        sorted_participants.each do |participant|
          gid = unique_uuid(gid, participant)
        end

        gid
      end

      def generate_user_checksum(sessions)
        list = Array(sessions).map do |s|
          s.is_a?(Hash) ? s['session_id'] || s[:session_id] : s.session_id
        end.compact.sort
        return '' if list.empty?

        Digest::MD5.hexdigest(list.join)
      end

      def chunked(source, size)
        source.each_slice(size).to_a
      end

      def make_unique_string_slice(strings)
        strings.uniq
      end

      def unique_object_id(*args)
        md5 = Digest::MD5.new
        args.flatten.compact.each { |s| md5 << s.to_s }
        digest = md5.digest
        digest = digest.dup
        digest[6] = ((digest[6].ord & 0x0f) | 0x30).chr
        digest[8] = ((digest[8].ord & 0x3f) | 0x80).chr
        MixinBot::UUID.new(raw: digest).unpacked
      end

      def generate_trace_from_hash(hash, output_index = 0)
        md5 = Digest::MD5.new
        md5 << hash
        md5 << [output_index].pack('c*') if output_index.positive? && output_index < 256
        digest = md5.digest
        digest[6] = ((digest[6].ord & 0x0f) | 0x30).chr
        digest[8] = ((digest[8].ord & 0x3f) | 0x80).chr

        MixinBot::UUID.new(raw: digest).unpacked
      end

      # decrypt the encrpted pin, just for test
      def decrypt_pin(msg, shared_key:)
        msg = Base64.urlsafe_decode64 msg
        iv = msg[0..15]
        cipher = msg[16..47]
        alg = 'AES-256-CBC'
        decode_cipher = OpenSSL::Cipher.new(alg)
        decode_cipher.decrypt
        decode_cipher.iv = iv
        decode_cipher.key = shared_key
        decode_cipher.update(cipher)
      end

      # use timestamp(timestamp) for iterator as default: must be bigger than the previous,
      # the first time must be greater than 0. After a new session created, it will be reset to 0.
      def encrypt_pin(pin, **kwargs)
        pin = MixinBot.utils.decode_key pin

        shared_key = kwargs[:shared_key]
        raise ArgumentError, 'shared_key is required' if shared_key.blank?

        iterator ||= kwargs[:iterator] || Time.now.utc.to_i
        tszero = iterator % 0x100
        tsone = (iterator % 0x10000) >> 8
        tstwo = (iterator % 0x1000000) >> 16
        tsthree = (iterator % 0x100000000) >> 24
        tsstring = "#{tszero.chr}#{tsone.chr}#{tstwo.chr}#{tsthree.chr}\u0000\u0000\u0000\u0000"
        encrypt_content = pin + tsstring + tsstring
        pad_count = 16 - (encrypt_content.length % 16)
        padded_content =
          if pad_count.positive?
            encrypt_content + (pad_count.chr * pad_count)
          else
            encrypt_content
          end

        alg = 'AES-256-CBC'
        aes = OpenSSL::Cipher.new(alg)
        iv = OpenSSL::Cipher.new(alg).random_iv
        aes.encrypt
        aes.key = shared_key
        aes.iv = iv
        cipher = aes.update(padded_content)
        msg = iv + cipher
        Base64.urlsafe_encode64 msg, padding: false
      end

      def tip_public_key(key, counter: 0)
        raise ArgumentError, 'invalid key' if key.size < 32

        (key[0...32].bytes + MixinBot::Utils.encode_uint64(counter + 1)).pack('c*').unpack1('H*')
      end

      def hash_scalar(pkey, output_index)
        tmp = [output_index].pack('Q<').reverse

        hash1 = Digest::Blake3.digest(pkey + tmp)
        hash2 = Digest::Blake3.digest hash1

        hash3 = Digest::Blake3.digest(hash1 + hash2)
        hash4 = Digest::Blake3.digest hash3

        hash3 + hash4
      end

      def multiply_keys(public_key:, private_key:)
        scalar = scalar_from_bytes(private_key).x.to_i

        # libsodium multiplies a canonical, on-curve point that is not of low
        # order, and checks the point itself.
        product = Sodium.ed25519_point_mult(public_key, scalar)
        return product if product

        # Not a point libsodium multiplies: JOSE raises for an invalid one and
        # multiplies a low-order point itself.
        (JOSE::JWA::Edwards25519Point.stdbase.decode(public_key) * scalar).encode
      end

      def derive_ghost_public_key(private_key, view_key, spend_key, index)
        mult_value = multiply_keys(public_key: view_key, private_key:)

        x = hash_scalar mult_value, index

        p2 = ed25519_base_mult scalar_from_bytes(x).x.to_i

        # +p2+ is a point this gem produced, so only +spend_key+ is checked.
        # Not a point libsodium adds to: JOSE decodes and adds it as before.
        Sodium.ed25519_add(spend_key, p2, other_is_valid: true) || begin
          base = JOSE::JWA::Edwards25519Point.stdbase
          point = base.decode(spend_key) + (base * scalar_from_bytes(x).x.to_i)
          point.encode
        end
      end

      def derive_ghost_private_key(public_key, view_key, spend_key, index)
        mult_value = multiply_keys(public_key:, private_key: view_key)

        x = hash_scalar mult_value, index

        x_scalar = scalar_from_bytes x
        y_scalar = scalar_from_bytes spend_key

        (x_scalar + y_scalar).to_bytes(32)
      end

      private

      # scalar * B as a compressed point
      def ed25519_base_mult(scalar)
        Sodium.ed25519_base_mult(scalar) || (JOSE::JWA::Edwards25519Point.stdbase * scalar).encode
      end
    end
  end
end

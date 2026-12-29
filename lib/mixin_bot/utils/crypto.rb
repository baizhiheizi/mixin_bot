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
      PIN_ITERATOR_LOCK = Mutex.new
      private_constant :PIN_ITERATOR_LOCK

      def sha3_256(data) # rubocop:disable Naming/VariableNumber
        OpenSSL::Digest.new('SHA3-256').digest(data)
      end

      def sha3_256_hex(data)
        OpenSSL::Digest.new('SHA3-256').hexdigest(data)
      end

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
        jti = Support.presence(kwargs[:request_id]) || SecureRandom.uuid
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

        sign_jwt_payload(payload, private_key)
      end

      ##
      # Generates an OAuth access token (Go SignOauthAccessToken / Node
      # signOauthAccessToken). Claims are iss, aid, iat, exp, jti, sig, scp.
      def oauth_access_token(method, uri, body = '', **kwargs)
        authorization_id = kwargs[:authorization_id]
        raise ArgumentError, 'authorization_id is required' if Support.blank?(authorization_id)

        sig = Digest::SHA256.hexdigest(method + uri + body.to_s)
        now = Time.now.utc
        iat = now.to_i
        exp = (now + (kwargs[:exp_in] || 300)).to_i
        scp = kwargs[:scp] || kwargs[:scope] || 'FULL'
        jti = Support.presence(kwargs[:request_id]) || SecureRandom.uuid
        iss = kwargs[:app_id] || MixinBot.config.app_id
        private_key = kwargs[:private_key] || MixinBot.config.session_private_key

        payload = {
          iss:,
          aid: authorization_id,
          iat:,
          exp:,
          jti:,
          sig:,
          scp:
        }

        sign_jwt_payload(payload, private_key)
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
      ED25519_JWT_HEADER = Support::Base64.urlsafe_encode64('{"alg":"EdDSA","typ":"JWT"}', padding: false).freeze
      RS512_JWT_HEADER = Support::Base64.urlsafe_encode64('{"alg":"RS512","typ":"JWT"}', padding: false).freeze

      def ed25519_jwt(payload, signing_key)
        claims = Support::Base64.urlsafe_encode64(JSON.generate(payload.sort.to_h), padding: false)
        signing_input = "#{ED25519_JWT_HEADER}.#{claims}"
        # libsodium only, so that a key it does not sign with leaves the token
        # to the pure-Ruby fallback instead of raising here
        signature = Sodium.ed25519_sign(signing_input, signing_key)
        return unless signature

        "#{signing_input}.#{Support::Base64.urlsafe_encode64(signature, padding: false)}"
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
        Support::Base64.urlsafe_encode64 Digest::SHA256.digest(verifier), padding: false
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
          private_key: Support::Base64.urlsafe_encode64(signing_key, padding: false),
          public_key: Support::Base64.urlsafe_encode64(public_key, padding: false)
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
        Sodium.ed25519_keypair(seed) || Ed25519Fallback.ed25519_keypair(seed)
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
        Sodium.ed25519_sign(message, signing_key) || Ed25519Fallback.ed25519_sign(message, signing_key)
      end

      ##
      # The Curve25519 public key of an Ed25519 public key.
      #
      # @param public_key [String] 32-byte Ed25519 public key
      # @return [String] 32-byte Curve25519 public key
      # @raise [ArgumentError] if +public_key+ is not a valid point
      #
      def ed25519_pk_to_curve25519(public_key)
        Sodium.ed25519_pk_to_curve25519(public_key) || Ed25519Fallback.pk_to_curve25519(public_key)
      end

      ##
      # The Curve25519 private key of a 64-byte Ed25519 signing key.
      #
      def ed25519_sk_to_curve25519(signing_key)
        Sodium.ed25519_sk_to_curve25519(signing_key) || Ed25519Fallback.sk_to_curve25519(signing_key)
      end

      ##
      # The Curve25519 private key of a 32-byte Ed25519 seed.
      #
      def ed25519_secret_to_curve25519(seed)
        Ed25519Fallback.secret_to_curve25519(seed)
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
        Sodium.x25519(scalar, point) || Ed25519Fallback.x25519(scalar, point)
      end

      def message_shared_key(scalar, point)
        raise ArgumentError, 'invalid Curve25519 public key' unless point.bytesize == 32

        # RFC 7748 masks the high bit of u, as the Go X25519 implementation does.
        high = point.getbyte(31)
        point = point.dup.tap { |bytes| bytes.setbyte(31, high & 127) } if high >= 128
        x25519(scalar, point)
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
      # @return [MixinBot::Utils::Scalar] the scalar value
      #
      def scalar_from_bytes(raw)
        Scalar.from_bytes(raw)
      end

      def sign(msg, key:)
        sign_transaction_hash(Digest::Blake3.digest(msg), key:, public_key: shared_public_key(key))
      end

      def sign_transaction_hash(msg, key:, public_key:)
        y_scalar = scalar_from_bytes key

        key_digest = Digest::SHA512.digest key
        msg_digest = Digest::SHA512.digest(key_digest[-32...] + msg)

        z_scalar = scalar_from_bytes msg_digest[...64]

        r_point = ed25519_base_mult z_scalar.x.to_i

        hram_digest = Digest::SHA512.digest(r_point + public_key + msg)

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

      # Stable ghost-key hint for a trace and output slot, matching the Go and
      # Node SDKs: md5(traceHash || seedHash) where seedHash is blake3 of the
      # 32-byte trace hash followed by the minimal big-endian output index.
      def safe_ghost_hint(trace_id, output_index)
        raise ArgumentError, 'trace_id is required' if Support.blank?(trace_id)
        raise ArgumentError, 'invalid ghost output index' unless output_index.is_a?(Integer) && output_index >= 0

        trace_hash = Digest::Blake3.digest(trace_id.to_s)
        index_bytes = output_index.zero? ? ''.b : MixinBot::Utils.pack_int(output_index)
        seed_hash = Digest::Blake3.digest(trace_hash + index_bytes)
        unique_object_id(trace_hash.unpack1('H*'), seed_hash.unpack1('H*'))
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
        msg = Support::Base64.urlsafe_decode64(msg)
        decode_cipher = OpenSSL::Cipher.new('AES-256-CBC').decrypt
        decode_cipher.iv = msg.byteslice(0, 16)
        decode_cipher.key = shared_key
        decode_cipher.update(msg.byteslice(16..)) + decode_cipher.final
      end

      def encrypt_pin(pin, **kwargs)
        pin = pin_bytes(pin)

        shared_key = kwargs[:shared_key]
        raise ArgumentError, 'shared_key is required' if Support.blank?(shared_key)
        raise ArgumentError, 'pin is required' if Support.blank?(pin)

        now = Time.now
        iterator = kwargs[:iterator]
        iterator ||= PIN_ITERATOR_LOCK.synchronize do
          @pin_iterator = [((now.to_i * 1_000_000_000) + now.nsec), @pin_iterator.to_i + 1].max
        end
        raise ArgumentError, 'invalid PIN iterator' unless iterator.is_a?(Integer) && iterator.between?(1, (1 << 64) - 1)

        plaintext = pin.b + [now.to_i, iterator].pack('Q<2')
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

      def hash_scalar(pkey, output_index)
        raise ArgumentError, 'invalid ghost output index' unless output_index.is_a?(Integer) && output_index.between?(0, (1 << 64) - 1)

        tmp = +''.b
        while output_index >= 128
          tmp << ((output_index & 127) | 128)
          output_index >>= 7
        end
        tmp << output_index

        hash1 = Digest::Blake3.digest(pkey + tmp)
        hash2 = Digest::Blake3.digest hash1

        scalar = scalar_from_bytes(hash1 + hash2).to_bytes(256)
        hash3 = Digest::Blake3.digest(scalar)
        hash4 = Digest::Blake3.digest hash3

        hash3 + hash4
      end

      def generate_xin_ghost_keys(members, index, trace_id: nil, spend_key: nil)
        raw_scalar =
          if Support.present?(trace_id)
            deterministic_xin_ghost_seed(trace_id, index, spend_key)
          else
            SecureRandom.random_bytes(64)
          end

        scalar = scalar_from_bytes(raw_scalar).to_bytes(256)
        keys = members.map do |member|
          payload = parse_main_address(member)
          derive_ghost_public_key(scalar, payload.byteslice(32, 32), payload.byteslice(0, 32), index).unpack1('H*')
        end
        { 'mask' => shared_public_key(scalar).unpack1('H*'), 'keys' => keys }
      end

      def valid_xin_point?(encoded)
        return Sodium.ed25519_point?(encoded) if Sodium::CORE

        Ed25519Fallback.valid_point?(encoded)
      end

      def multiply_keys(public_key:, private_key:)
        scalar = scalar_from_bytes(private_key).x.to_i

        # libsodium multiplies a canonical, on-curve point that is not of low
        # order, and checks the point itself.
        product = Sodium.ed25519_point_mult(public_key, scalar)
        return product if product

        # Not a point libsodium multiplies: fallback raises for an invalid one
        # and multiplies a low-order point itself.
        Ed25519Fallback.point_mult(public_key, scalar)
      end

      def derive_ghost_public_key(private_key, view_key, spend_key, index)
        mult_value = multiply_keys(public_key: view_key, private_key:)

        x = hash_scalar mult_value, index

        p2 = ed25519_base_mult scalar_from_bytes(x).x.to_i

        # +p2+ is a point this gem produced, so only +spend_key+ is checked.
        # Not a point libsodium adds to: fallback decodes and adds it as before.
        Sodium.ed25519_add(spend_key, p2, other_is_valid: true) || Ed25519Fallback.add_points(spend_key, p2)
      end

      def derive_ghost_private_key(public_key, view_key, spend_key, index)
        mult_value = multiply_keys(public_key:, private_key: view_key)

        x = hash_scalar mult_value, index

        x_scalar = scalar_from_bytes x
        y_scalar = scalar_from_bytes spend_key

        (x_scalar + y_scalar).to_bytes(256)
      end

      private

      def deterministic_xin_ghost_seed(trace_id, output_index, spend_key)
        valid_index = output_index.is_a?(Integer) && output_index.between?(0, (1 << 64) - 1)
        raise ArgumentError, 'invalid ghost output index' unless valid_index

        trace_hash = Digest::Blake3.digest(trace_id.to_s)
        index_bytes = output_index.zero? ? ''.b : MixinBot::Utils.pack_int(output_index)
        seed_hash = Digest::Blake3.digest(trace_hash + index_bytes)

        decoded = MixinBot.utils.decode_key(spend_key || MixinBot.config.spend_key)
        raise ArgumentError, 'invalid spend key' unless decoded.is_a?(String) && decoded.bytesize >= 32

        priv_hash = Digest::Blake3.digest(seed_hash + decoded.byteslice(0, 32))
        trace_hash + priv_hash
      end

      def sign_jwt_payload(payload, private_key)
        if Support.blank?(private_key)
          raise ConfigurationNotValidError, 'private_key is required'
        elsif private_key.size == 64
          ed25519_jwt(payload, private_key) || sign_ed25519_jwt_fallback(payload, private_key)
        else
          sign_rs512_jwt(payload, private_key)
        end
      end

      def sign_ed25519_jwt_fallback(payload, private_key)
        claims = Support::Base64.urlsafe_encode64(JSON.generate(payload.sort.to_h), padding: false)
        signing_input = "#{ED25519_JWT_HEADER}.#{claims}"
        signature = Ed25519Fallback.ed25519_sign(signing_input, private_key)
        "#{signing_input}.#{Support::Base64.urlsafe_encode64(signature, padding: false)}"
      end

      def sign_rs512_jwt(payload, private_key)
        rsa_key = OpenSSL::PKey.read(private_key)
        raise ConfigurationNotValidError, 'RS512 JWT signing requires an RSA private key' unless rsa_key.is_a?(OpenSSL::PKey::RSA)

        claims = Support::Base64.urlsafe_encode64(JSON.generate(payload.sort.to_h), padding: false)
        signing_input = "#{RS512_JWT_HEADER}.#{claims}"
        signature = rsa_key.sign(OpenSSL::Digest.new('SHA512'), signing_input)
        "#{signing_input}.#{Support::Base64.urlsafe_encode64(signature, padding: false)}"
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

      # scalar * B as a compressed point
      def ed25519_base_mult(scalar)
        Sodium.ed25519_base_mult(scalar) || Ed25519Fallback.base_mult(scalar)
      end
    end
  end
end

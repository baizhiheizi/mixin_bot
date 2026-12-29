# frozen_string_literal: true

module MixinBot
  module Utils
    ##
    # The libsodium calls behind the SDK's curve arithmetic, bound through
    # RbNaCl's FFI setup (rbnacl is a runtime dependency and loads libsodium
    # when the gem is required).
    #
    # Before this module the work went to JOSE's pure-Ruby curve
    # implementations: about 6 ms and 44 000 objects per scalar
    # multiplication, paid once per encrypted message, once more per session
    # of that message, per Safe signature and per ghost key.
    #
    # Every function returns what the JOSE call returns for the inputs
    # libsodium accepts, and nil for anything else, so that the caller can
    # fall back to the JOSE code, which then computes or raises exactly as it
    # always did. What libsodium refuses: low-order and non-canonical points,
    # a shared secret of all zeros, and a product that is the identity point.
    #
    # Only public libsodium functions are bound. The scalar multiplications use
    # the *noclamp* variants (libsodium >= 1.0.18), which take the scalar as it
    # is — every scalar the gem passes is reduced modulo L, so there is nothing
    # to clamp — and which validate their point argument themselves, so a
    # caller does not have to pay for a separate check. What they refuse, they
    # refuse for the same reason `crypto_core_ed25519_is_valid_point` does:
    # a point that is not canonical, not on the curve, of low order, or off the
    # main subgroup.
    #
    # The Edwards point functions need libsodium >= 1.0.18; where they are
    # missing {CORE} is false and the callers' JOSE fallbacks stay in use.
    #
    # @api private
    module Sodium
      extend RbNaCl::Sodium

      POINT_BYTES = 32
      ZERO_POINT = ("\0" * POINT_BYTES).b.freeze
      BASE_POINT = ['5866666666666666666666666666666666666666666666666666666666666666'].pack('H*').freeze
      WORD_MASK = (1 << 64) - 1
      # the group order; a scalar that is a multiple of it multiplies to the identity
      L = (1 << 252) + 27_742_317_777_372_353_535_851_937_790_883_648_493
      # the noclamp multiplications mask bit 255; the gem's scalars are below 2**253 anyway
      TWO_254 = 1 << 254
      # the identity point (0, 1), as RFC 8032 encodes a zero product
      IDENTITY = ("\x01".b + ("\0".b * (POINT_BYTES - 1))).freeze

      sodium_function :scalarmult_curve25519, :crypto_scalarmult_curve25519, %i[pointer pointer pointer]
      sodium_function :pk_to_curve25519, :crypto_sign_ed25519_pk_to_curve25519, %i[pointer pointer]
      sodium_function :sk_to_curve25519, :crypto_sign_ed25519_sk_to_curve25519, %i[pointer pointer]
      sodium_function :seed_keypair, :crypto_sign_ed25519_seed_keypair, %i[pointer pointer pointer]
      sodium_function :sign_detached, :crypto_sign_detached, %i[pointer pointer pointer ulong_long pointer]

      CORE =
        begin
          sodium_function :noclamp_base, :crypto_scalarmult_ed25519_base_noclamp, %i[pointer pointer]
          sodium_function :noclamp_point, :crypto_scalarmult_ed25519_noclamp, %i[pointer pointer pointer]
          sodium_function :sodium_add, :crypto_core_ed25519_add, %i[pointer pointer pointer]
          sodium_function_with_return_code :is_valid_point, :crypto_core_ed25519_is_valid_point, %i[pointer]
          true
        rescue FFI::NotFoundError
          false
        end

      module_function

      # [public_key, signing_key] for a 32-byte seed, the signing key being seed + public_key.
      # nil for a seed of any other size.
      def ed25519_keypair(seed)
        return unless bytes32?(seed)

        public_key = RbNaCl::Util.zeros(POINT_BYTES)
        signing_key = RbNaCl::Util.zeros(POINT_BYTES * 2)
        seed_keypair(public_key, signing_key, seed) && [public_key, signing_key]
      end

      # 64-byte Ed25519 signature. nil unless the message is a String and the signing key 64 bytes.
      def ed25519_sign(message, signing_key)
        return unless message.is_a?(String) && signing_key.is_a?(String) && signing_key.bytesize == POINT_BYTES * 2

        signature = RbNaCl::Util.zeros(POINT_BYTES * 2)
        sign_detached(signature, nil, message, message.bytesize, signing_key) && signature
      end

      # Curve25519 public key for an Ed25519 public key. nil unless it is a point libsodium accepts.
      def ed25519_pk_to_curve25519(public_key)
        return unless bytes32?(public_key)

        curve_public_key = RbNaCl::Util.zeros(POINT_BYTES)
        pk_to_curve25519(curve_public_key, public_key) && curve_public_key
      end

      # Curve25519 private key for a 64-byte Ed25519 signing key. nil for any other size.
      def ed25519_sk_to_curve25519(signing_key)
        return unless signing_key.is_a?(String) && signing_key.bytesize == POINT_BYTES * 2

        curve_secret_key = RbNaCl::Util.zeros(POINT_BYTES)
        sk_to_curve25519(curve_secret_key, signing_key) && curve_secret_key
      end

      # X25519 shared secret for a 32-byte scalar and a canonical 32-byte u.
      # nil otherwise: JOSE reduces a u of 2**255 or more modulo p where
      # libsodium masks its high bit, and raises instead of returning zeros.
      def x25519(scalar, point)
        return unless bytes32?(scalar) && bytes32?(point) && point.getbyte(POINT_BYTES - 1) < 0x80

        shared = RbNaCl::Util.zeros(POINT_BYTES)
        return unless scalarmult_curve25519(shared, scalar, point) && shared != ZERO_POINT

        shared
      end

      # scalar * B for an Integer 0 <= scalar < 2**254, as a compressed point. nil for anything else, and without {CORE}.
      def ed25519_base_mult(scalar)
        return unless scalar?(scalar)

        product = RbNaCl::Util.zeros(POINT_BYTES)
        return product if noclamp_base(product, little_endian(scalar))

        # libsodium refuses a product that is the identity, which is what a
        # scalar that is a multiple of L multiplies to; JOSE encodes it as (0, 1).
        (scalar % L).zero? ? IDENTITY : nil
      end

      # Whether libsodium multiplies +point+: a canonical, on-curve encoding that is not of low order.
      def ed25519_point?(point)
        CORE && bytes32?(point) && is_valid_point(point) == 1
      end

      # scalar * P for a point {#ed25519_point?} accepts and an Integer 0 <= scalar < 2**254. nil otherwise.
      def ed25519_point_mult(point, scalar)
        return unless scalar?(scalar) && bytes32?(point)

        product = RbNaCl::Util.zeros(POINT_BYTES)
        return product if noclamp_point(product, little_endian(scalar), point)

        # Refused: either a point libsodium does not multiply, or the identity
        # product of a scalar that is a multiple of L. Only the latter is ours
        # to answer, and only for a point it would have multiplied.
        (scalar % L).zero? && ed25519_point?(point) ? IDENTITY : nil
      end

      # P + Q for two points {#ed25519_point?} accepts. nil otherwise.
      #
      # +other_is_valid+ skips the check of +other+, for a point this module
      # produced itself: {#ed25519_base_mult} returns a point of the
      # prime-order subgroup, or the identity, and libsodium adds both.
      def ed25519_add(point, other, other_is_valid: false)
        return unless ed25519_point?(point) && (other_is_valid || ed25519_point?(other))

        sum = RbNaCl::Util.zeros(POINT_BYTES)
        sodium_add(sum, point, other) && sum
      end

      # An Integer below 2**255 as 32 little-endian bytes.
      def little_endian(int)
        [int & WORD_MASK, (int >> 64) & WORD_MASK, (int >> 128) & WORD_MASK, (int >> 192) & WORD_MASK].pack('Q<4')
      end

      def bytes32?(bytes)
        bytes.is_a?(String) && bytes.bytesize == POINT_BYTES
      end

      # The Edwards point functions are there, and +scalar+ is an Integer they can take
      def scalar?(scalar)
        CORE && scalar.is_a?(Integer) && scalar >= 0 && scalar < TWO_254
      end

      if CORE
        # the binding multiplies the base point by one as it should
        base = RbNaCl::Util.zeros(POINT_BYTES)
        raise 'libsodium produced an unexpected Ed25519 base point' unless noclamp_base(base, little_endian(1)) && base == BASE_POINT
      end
    end

    private_constant :Sodium
  end
end

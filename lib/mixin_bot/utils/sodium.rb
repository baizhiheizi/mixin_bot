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
    # and for X25519 a shared secret of all zeros (JOSE raises there).
    #
    # Only public libsodium functions are bound. Its scalar multiplication
    # functions clamp the scalar (clear its low 3 bits, set bit 254), so a
    # scalar below 2**254 is split as
    #
    #   a * P = ((a & ~7) | 2**254) * P  -  2**254 * P  +  (a & 7) * P
    #
    # in which the first scalar is one that clamping leaves unchanged. Every
    # scalar the gem passes is reduced modulo L (and L < 2**253), so that
    # covers all of them; a wider one is left to the JOSE code.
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
      # the scalar multiplication splits off bit 254 (see above), so it holds for scalars below 2**254; wider ones go to the JOSE code
      TWO_254 = 1 << 254
      # 8 * INVERSE_EIGHT = 3L + 1 = 1 (mod L)
      INVERSE_EIGHT = ((3 * JOSE::JWA::Edwards25519Point::L) + 1) / 8

      sodium_function :scalarmult_curve25519, :crypto_scalarmult_curve25519, %i[pointer pointer pointer]
      sodium_function :pk_to_curve25519, :crypto_sign_ed25519_pk_to_curve25519, %i[pointer pointer]
      sodium_function :seed_keypair, :crypto_sign_ed25519_seed_keypair, %i[pointer pointer pointer]
      sodium_function :sign_detached, :crypto_sign_detached, %i[pointer pointer pointer ulong_long pointer]

      CORE =
        begin
          sodium_function :scalarmult_base, :crypto_scalarmult_ed25519_base, %i[pointer pointer]
          sodium_function :scalarmult_point, :crypto_scalarmult_ed25519, %i[pointer pointer pointer]
          sodium_function :sodium_add, :crypto_core_ed25519_add, %i[pointer pointer pointer]
          sodium_function :sodium_sub, :crypto_core_ed25519_sub, %i[pointer pointer pointer]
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

        low = scalar & 7
        product = sub(clamped_base_mult((scalar & ~7) | TWO_254), BASE_254)
        return product unless product && low.positive?

        add product, BASE_MULTIPLES[low]
      end

      # Whether libsodium multiplies +point+: a canonical, on-curve encoding that is not of low order.
      def ed25519_point?(point)
        CORE && bytes32?(point) && is_valid_point(point) == 1
      end

      # scalar * P for a point {#ed25519_point?} accepts and an Integer 0 <= scalar < 2**254. nil otherwise.
      def ed25519_point_mult(point, scalar)
        return unless scalar?(scalar) && ed25519_point?(point)

        product = sub(clamped_point_mult(point, (scalar & ~7) | TWO_254), clamped_point_mult(point, TWO_254))
        return product unless product && scalar.anybits?(7)

        add product, small_multiple(point, scalar & 7)
      end

      # P + Q for two points {#ed25519_point?} accepts. nil otherwise.
      def ed25519_add(point, other)
        return unless ed25519_point?(point) && ed25519_point?(other)

        sum = RbNaCl::Util.zeros(POINT_BYTES)
        sodium_add(sum, point, other) && sum
      end

      # factor * P for 0 < factor < 8, by doubling and adding
      def small_multiple(point, factor)
        multiple = nil
        addend = point
        while factor.positive?
          multiple = multiple ? add(multiple, addend) : addend if factor.odd?
          addend = add(addend, addend) if (factor >> 1).positive?
          factor >>= 1
        end
        multiple
      end

      # clamp(scalar) * B, through the public (clamping) base point function
      def clamped_base_mult(scalar)
        product = RbNaCl::Util.zeros(POINT_BYTES)
        scalarmult_base(product, little_endian(scalar)) && product
      end

      # clamp(scalar) * P, for a scalar that clamping leaves unchanged
      def clamped_point_mult(point, scalar)
        product = RbNaCl::Util.zeros(POINT_BYTES)
        scalarmult_point(product, little_endian(scalar), point) && product
      end

      def add(point, other)
        sum = RbNaCl::Util.zeros(POINT_BYTES)
        sodium_add(sum, point, other) && sum
      end

      def sub(point, other)
        difference = RbNaCl::Util.zeros(POINT_BYTES)
        sodium_sub(difference, point, other) && difference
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
        # 2**254 * B, then B itself as (8 * INVERSE_EIGHT mod L) * B, and two to seven times B
        BASE_254 = clamped_base_mult(TWO_254).freeze
        base = sub(clamped_base_mult(TWO_254 + (8 * INVERSE_EIGHT)), BASE_254)
        raise 'libsodium produced an unexpected Ed25519 base point' unless base == BASE_POINT

        multiples = [base.freeze]
        (2..7).each { |k| multiples << add(multiples[k - 2], multiples.first) }
        BASE_MULTIPLES = [nil, *multiples.map(&:freeze)].freeze
      end
    end

    private_constant :Sodium
  end
end

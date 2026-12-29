# frozen_string_literal: true

module MixinBot
  module Utils
    # Pure-Ruby RFC 8032 / RFC 7748 fallback for inputs libsodium refuses
    # (low-order / non-canonical points, wrong lengths, or libsodium < 1.0.18).
    # Error classes and messages intentionally match the historical JOSE oracle
    # pinned by test/fixtures/golden/curve_math.json.
    module Ed25519Fallback
      P = (1 << 255) - 19
      L = Scalar::L
      A24 = 121_665
      BASE_Y = (4 * 5.pow(P - 2, P)) % P
      D = (-121_665 * 121_666.pow(P - 2, P)) % P
      SQRT_M1 = 2.pow((P - 1) / 4, P)
      IDENTITY = [0, 1, 1, 0].freeze
      BASE_X = begin
        y2 = (BASE_Y * BASE_Y) % P
        x2 = ((y2 - 1) * ((D * y2) + 1).pow(P - 2, P)) % P
        x = x2.pow((P + 3) / 8, P)
        x = (x * SQRT_M1) % P unless (((x * x) - x2) % P).zero?
        x = P - x if x.odd?
        x
      end
      BASE_POINT = [BASE_X, BASE_Y, 1, (BASE_X * BASE_Y) % P].freeze

      module_function

      def mod_inv(value)
        reduced = value % P
        raise OpenSSL::BNError, 'no inverse' if reduced.zero?

        reduced.pow(P - 2, P)
      end

      def int_from_le(bytes)
        value = 0
        bytes.bytes.reverse_each { |byte| value = (value << 8) | byte }
        value
      end

      def int_to_le(value)
        out = String.new(encoding: Encoding::BINARY, capacity: 32)
        32.times do
          out << (value & 0xff)
          value >>= 8
        end
        out
      end

      def clamp_bytes(bytes)
        clamped = bytes.bytes
        clamped[0] &= 248
        clamped[31] &= 127
        clamped[31] |= 64
        clamped.pack('C*')
      end

      def decode_point(bytes)
        raise ::ArgumentError, 's must be 32 bytes' unless bytes.is_a?(String) && bytes.bytesize == 32

        encoded = int_from_le(bytes)
        y = encoded & ((1 << 255) - 1)
        sign = (encoded >> 255) & 1
        raise ::ArgumentError, "x is larger than or equal to p (#{y})" if y >= P

        y2 = (y * y) % P
        x2 = ((y2 - 1) * mod_inv((D * y2) + 1)) % P
        x = x2.pow((P + 3) / 8, P)
        x = (x * SQRT_M1) % P unless (((x * x) - x2) % P).zero?
        raise ::ArgumentError, 'decode error' unless (((x * x) - x2) % P).zero?

        x = P - x if (x & 1) != sign
        [x, y, 1, (x * y) % P]
      end

      def encode_point(point)
        zi = mod_inv(point[2])
        x = (point[0] * zi) % P
        y = (point[1] * zi) % P
        int_to_le(y | ((x & 1) << 255))
      end

      def point_add(first, second)
        a = ((first[1] - first[0]) * (second[1] - second[0])) % P
        b = ((first[1] + first[0]) * (second[1] + second[0])) % P
        c = (first[3] * 2 * D * second[3]) % P
        d = (first[2] * 2 * second[2]) % P
        e = (b - a) % P
        f = (d - c) % P
        g = (d + c) % P
        h = (b + a) % P
        [(e * f) % P, (g * h) % P, (f * g) % P, (e * h) % P]
      end

      def scalar_mult(point, scalar)
        result = IDENTITY
        addend = point
        k = scalar
        while k.positive?
          result = point_add(result, addend) if k.odd?
          addend = point_add(addend, addend)
          k >>= 1
        end
        result
      end

      def base_mult(scalar)
        encode_point(scalar_mult(BASE_POINT, scalar))
      end

      def point_mult(public_key, scalar)
        encode_point(scalar_mult(decode_point(public_key), scalar))
      end

      def add_points(first, second)
        encode_point(point_add(decode_point(first), decode_point(second)))
      end

      def valid_point?(encoded)
        point = decode_point(encoded)
        encode_point(point) == encoded &&
          encoded != Sodium::IDENTITY &&
          encode_point(scalar_mult(point, L)) == Sodium::IDENTITY
      rescue ::ArgumentError, OpenSSL::BNError
        false
      end

      def ed25519_keypair(seed)
        raise ::ArgumentError, 'secret must be 32 bytes' unless seed.is_a?(String) && seed.bytesize == 32

        a = int_from_le(clamp_bytes(Digest::SHA512.digest(seed).byteslice(0, 32)))
        public_key = base_mult(a)
        [public_key, seed.b + public_key]
      end

      def ed25519_sign(message, signing_key)
        raise ::ArgumentError, 'sk must be 64 bytes' unless signing_key.is_a?(String) && signing_key.bytesize == 64
        unless message.is_a?(String)
          raise ::TypeError, "no implicit conversion of #{message.nil? ? 'nil' : message.class} into String"
        end

        digest = Digest::SHA512.digest(signing_key.byteslice(0, 32))
        a = int_from_le(clamp_bytes(digest.byteslice(0, 32)))
        prefix = digest.byteslice(32, 32)
        pk = signing_key.byteslice(32, 32)
        r = int_from_le(Digest::SHA512.digest(prefix + message)) % L
        r_bytes = base_mult(r)
        k = int_from_le(Digest::SHA512.digest(r_bytes + pk + message)) % L
        s = (r + (k * a)) % L
        r_bytes + int_to_le(s)
      end

      def secret_to_curve25519(seed)
        raise ::ArgumentError, 'secret must be 32 bytes' unless seed.is_a?(String) && seed.bytesize == 32

        clamp_bytes(Digest::SHA512.digest(seed).byteslice(0, 32))
      end

      def sk_to_curve25519(signing_key)
        raise ::ArgumentError, 'sk must be 64 bytes' unless signing_key.is_a?(String) && signing_key.bytesize == 64

        secret_to_curve25519(signing_key.byteslice(0, 32))
      end

      def pk_to_curve25519(public_key)
        raise ::ArgumentError, 'pk must be 32 bytes' unless public_key.is_a?(String) && public_key.bytesize == 32

        point = decode_point(public_key)
        y = (point[1] * mod_inv(point[2])) % P
        u = ((1 + y) * mod_inv(1 - y)) % P
        int_to_le(u)
      end

      def x25519(scalar, point)
        unless scalar.is_a?(String) && scalar.bytesize == 32 && point.is_a?(String) && point.bytesize == 32
          raise ::ArgumentError, 'coordinate size must be 32 bytes'
        end

        k = int_from_le(clamp_bytes(scalar))
        # Match historical JOSE behavior: reduce u modulo p without masking bit 255.
        x1 = int_from_le(point) % P
        x2 = 1
        z2 = 0
        x3 = x1
        z3 = 1
        swap = 0

        254.downto(0) do |t|
          kt = (k >> t) & 1
          swap ^= kt
          if swap == 1
            x2, x3 = x3, x2
            z2, z3 = z3, z2
          end
          swap = kt

          a = (x2 + z2) % P
          aa = (a * a) % P
          b = (x2 - z2) % P
          bb = (b * b) % P
          e = (aa - bb) % P
          c = (x3 + z3) % P
          d = (x3 - z3) % P
          da = (d * a) % P
          cb = (c * b) % P
          x3 = ((da + cb)**2) % P
          z3 = (x1 * ((da - cb)**2)) % P
          x2 = (aa * bb) % P
          z2 = (e * (aa + (A24 * e))) % P
        end

        if swap == 1
          x2, x3 = x3, x2
          z2, z3 = z3, z2
        end

        int_to_le((x2 * mod_inv(z2)) % P)
      end
    end
  end
end

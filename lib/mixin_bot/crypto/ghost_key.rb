# frozen_string_literal: true

module MixinBot
  module Crypto
    # Safe ghost-key derivation and deterministic hint/seed computation.
    module GhostKey
      def safe_ghost_hint(trace_id, output_index)
        raise ArgumentError, 'trace_id is required' if Support.blank?(trace_id)
        raise ArgumentError, 'invalid ghost output index' unless output_index.is_a?(Integer) && output_index >= 0

        trace_hash, seed_hash = ghost_trace_and_seed_hashes(trace_id, output_index)
        unique_object_id(trace_hash.unpack1('H*'), seed_hash.unpack1('H*'))
      end

      def hash_scalar(pkey, output_index)
        valid_index = output_index.is_a?(Integer) && output_index.between?(0, (1 << 64) - 1)
        raise ArgumentError, 'invalid ghost output index' unless valid_index

        index_bytes = encode_varint(output_index)
        hash1 = MixinBot::Crypto::Blake3.digest(pkey + index_bytes)
        hash2 = MixinBot::Crypto::Blake3.digest(hash1)
        scalar = scalar_from_bytes(hash1 + hash2).to_bytes(256)
        hash3 = MixinBot::Crypto::Blake3.digest(scalar)
        hash4 = MixinBot::Crypto::Blake3.digest(hash3)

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

      def derive_ghost_public_key(private_key, view_key, spend_key, index)
        mult_value = multiply_keys(public_key: view_key, private_key:)
        scalar = scalar_from_bytes(hash_scalar(mult_value, index)).x
        p2 = ed25519_base_mult(scalar)

        MixinBot::Utils::Sodium.ed25519_add(spend_key, p2, other_is_valid: true) ||
          MixinBot::Utils::Ed25519Fallback.add_points(spend_key, p2)
      end

      def derive_ghost_private_key(public_key, view_key, spend_key, index)
        mult_value = multiply_keys(public_key:, private_key: view_key)
        x_scalar = scalar_from_bytes(hash_scalar(mult_value, index))
        y_scalar = scalar_from_bytes(spend_key)

        (x_scalar + y_scalar).to_bytes(256)
      end

      private

      def ghost_trace_and_seed_hashes(trace_id, output_index)
        trace_hash = MixinBot::Crypto::Blake3.digest(trace_id.to_s)
        index_bytes = output_index.zero? ? ''.b : MixinBot::Utils.pack_int(output_index)
        [trace_hash, MixinBot::Crypto::Blake3.digest(trace_hash + index_bytes)]
      end

      def deterministic_xin_ghost_seed(trace_id, output_index, spend_key)
        valid_index = output_index.is_a?(Integer) && output_index.between?(0, (1 << 64) - 1)
        raise ArgumentError, 'invalid ghost output index' unless valid_index

        trace_hash, seed_hash = ghost_trace_and_seed_hashes(trace_id, output_index)
        decoded = MixinBot.utils.decode_key(spend_key || MixinBot.config.spend_key)
        raise ArgumentError, 'invalid spend key' unless decoded.is_a?(String) && decoded.bytesize >= 32

        trace_hash + MixinBot::Crypto::Blake3.digest(seed_hash + decoded.byteslice(0, 32))
      end

      def encode_varint(value)
        tmp = +''.b
        while value >= 128
          tmp << ((value & 127) | 128)
          value >>= 7
        end
        tmp << value
      end
    end
  end
end

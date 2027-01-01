# frozen_string_literal: true

module MixinBot
  module Crypto
    # Hash and deterministic UUIDv3 helpers backed by stdlib OpenSSL, Digest, and pure-Ruby BLAKE3.
    module Digest
      def sha3_256(data) # rubocop:disable Naming/VariableNumber
        OpenSSL::Digest.new('SHA3-256').digest(data)
      end

      def sha3_256_hex(data)
        OpenSSL::Digest.new('SHA3-256').hexdigest(data)
      end

      def blake3(data)
        MixinBot::Crypto::Blake3.digest(data)
      end

      def blake3_hex(data)
        MixinBot::Crypto::Blake3.hexdigest(data)
      end

      def md5_uuid_v3(*parts)
        md5 = ::Digest::MD5.new
        parts.each { |part| md5 << part if part }
        digest = md5.digest
        digest.setbyte(6, (digest.getbyte(6) & 0x0f) | 0x30)
        digest.setbyte(8, (digest.getbyte(8) & 0x3f) | 0x80)
        MixinBot::UUID.new(raw: digest).unpacked
      end
    end
  end
end

# frozen_string_literal: true

require_relative 'crypto/blake3'
require_relative 'crypto/digest'
require_relative 'crypto/jwt'
require_relative 'crypto/ed25519'
require_relative 'crypto/ghost_key'
require_relative 'crypto/pin'
require_relative 'utils/address'
require_relative 'utils/amount'
require_relative 'utils/base58'
require_relative 'utils/cursor'
require_relative 'utils/decoder'
require_relative 'utils/encoder'
require_relative 'utils/identifiers'
require_relative 'utils/options'
require_relative 'utils/scalar'
require_relative 'utils/ed25519_fallback'
require_relative 'utils/sodium'

module MixinBot
  ##
  # Utility module providing various helper methods for Mixin Network operations.
  #
  # This module aggregates utility methods from several sub-modules:
  #
  # == Sub-modules
  #
  # [MixinBot::Utils::Address] Address-related utilities
  #   - Main address handling
  #   - Ghost key derivation
  #   - Address validation
  #
  # [MixinBot::Utils::Base58] Base58 of the bitcoin alphabet, as Mixin addresses use
  #   - Leading zero bytes become leading +1+s, and back
  #
  # [MixinBot::Crypto::Digest] SHA3-256, Blake3, and MD5 UUIDv3 helpers
  # [MixinBot::Crypto::JWT] JWT token generation and PKCE code challenges
  # [MixinBot::Crypto::Ed25519] Ed25519 / Curve25519 primitives (libsodium + pure-Ruby fallback)
  # [MixinBot::Crypto::GhostKey] Safe ghost-key derivation and deterministic hints
  # [MixinBot::Crypto::Pin] AES-256-CBC PIN encryption and TIP public key formatting
  # [MixinBot::Utils::Identifiers] Deterministic UUIDs, conversation IDs, checksums, and slicing
  # [MixinBot::Utils::Decoder] Data decoding utilities
  # [MixinBot::Utils::Encoder] Data encoding utilities
  # [MixinBot::Utils::Cursor] Forward-only reader over a binary String
  #
  module Utils
    extend MixinBot::Crypto::Digest
    extend MixinBot::Crypto::JWT
    extend MixinBot::Crypto::Ed25519
    extend MixinBot::Crypto::GhostKey
    extend MixinBot::Crypto::Pin
    extend MixinBot::Utils::Address
    extend MixinBot::Utils::Amount
    extend MixinBot::Utils::Decoder
    extend MixinBot::Utils::Encoder
    extend MixinBot::Utils::Identifiers
  end
end

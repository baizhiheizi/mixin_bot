# frozen_string_literal: true

require_relative 'utils/address'
require_relative 'utils/amount'
require_relative 'utils/base58'
require_relative 'utils/crypto'
require_relative 'utils/cursor'
require_relative 'utils/decoder'
require_relative 'utils/encoder'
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
  # [MixinBot::Utils::Crypto] Cryptographic operations
  #   - JWT token generation
  #   - Ed25519 / Curve25519 primitives (through libsodium)
  #   - Key generation and management
  #   - Transaction signing
  #   - PIN encryption
  #   - UUID generation
  #
  # [MixinBot::Utils::Decoder] Data decoding utilities
  #   - Integer decoding (Array of bytes, or binary String via +unpack_*+)
  #   - Transaction decoding
  #   - Key decoding
  #
  # [MixinBot::Utils::Encoder] Data encoding utilities
  #   - Integer encoding (Array of bytes, or binary String via +pack_*+)
  #   - Transaction encoding
  #   - Binary packing
  #
  # [MixinBot::Utils::Cursor] Forward-only reader over a binary String
  #   - Bounds-checked reads for decode paths
  #
  # == Usage
  #
  # Access utilities through the MixinBot.utils shortcut:
  #
  #   # Generate a unique UUID
  #   uuid = MixinBot.utils.unique_uuid(uuid1, uuid2)
  #
  #   # Generate access token
  #   token = MixinBot.utils.access_token('GET', '/me', '')
  #
  #   # Encode a transaction
  #   raw = MixinBot.utils.encode_raw_transaction(txn)
  #
  #   # Decode a key
  #   key = MixinBot.utils.decode_key(encoded_key)
  #
  #   # Build and read binary payloads (NFO memos, invoices, raw transactions)
  #   payload = MixinBot.utils.pack_uint16(4) + 'test'.b
  #   MixinBot::Utils::Cursor.new(payload).read_uint16   # => 4
  #
  module Utils
    extend MixinBot::Utils::Address
    extend MixinBot::Utils::Amount
    extend MixinBot::Utils::Crypto
    extend MixinBot::Utils::Decoder
    extend MixinBot::Utils::Encoder
  end
end

# frozen_string_literal: true

module MixinBot
  class Nfo
    NFT_MEMO_PREFIX = 'NFO'
    NFT_MEMO_VERSION = 0x00
    NFT_MEMO_DEFAULT_CHAIN = '43d61dcd-e413-450d-80b8-101d5e903357'
    NFT_MEMO_DEFAULT_CLASS = '3c8c161a18ae2c8b14fda1216fff7da88c419b5d'
    NULL_UUID = '00000000-0000-0000-0000-000000000000'

    attr_reader :prefix, :version, :raw
    attr_accessor :mask, :chain, :nm_class, :collection, :token, :extra, :memo, :hex

    def initialize(**kwargs)
      @prefix = NFT_MEMO_PREFIX
      @version = NFT_MEMO_VERSION
      @mask = kwargs[:mask] || 0
      @chain = kwargs[:chain] || NFT_MEMO_DEFAULT_CHAIN
      @nm_class = kwargs[:nm_class] || NFT_MEMO_DEFAULT_CLASS
      @collection = kwargs[:collection] || NULL_UUID
      @token = Support.presence(kwargs[:token])&.to_i
      @extra = kwargs[:extra]
      @memo = kwargs[:memo]
      @hex = kwargs[:hex]
    end

    def mint_memo
      raise MixinBot::InvalidNfoFormatError, 'token is required' if Support.blank?(token)
      raise MixinBot::InvalidNfoFormatError, 'extra must be 256-bit string' if Support.blank?(extra) || extra.size != 64

      @collection = NULL_UUID if Support.blank?(collection)
      @chain = NFT_MEMO_DEFAULT_CHAIN
      @nm_class = NFT_MEMO_DEFAULT_CLASS
      mark 0
      encode

      memo
    end

    def unique_token_id
      bytes = +''.b
      bytes << MixinBot::UUID.new(hex: chain).packed
      bytes << [nm_class].pack('H*')
      bytes << MixinBot::UUID.new(hex: collection).packed
      bytes << token_bytes

      md5 = Digest::MD5.new
      md5.update bytes
      digest = [md5.hexdigest].pack('H*')

      digest.setbyte(6, (digest.getbyte(6) & 0x0f) | 0x30)
      digest.setbyte(8, (digest.getbyte(8) & 0x3f) | 0x80)

      hex = digest.unpack1('H*')

      MixinBot::UUID.new(hex:).unpacked
    end

    def mark(*indexes)
      indexes.map do |index|
        raise ArgumentError, "invalid NFO memo index #{index}" if index >= 64 || index.negative?

        @mask = mask ^ (1 << index)
      end
    end

    # Builds the memo in one binary String buffer (see {Utils::Encoder#pack_int}).
    def encode
      bytes = +''.b

      bytes << prefix
      bytes << version

      if mask.zero?
        bytes << 0
      else
        bytes << 1
        bytes << MixinBot.utils.pack_uint64(mask)
        bytes << MixinBot::UUID.new(hex: chain).packed

        class_bytes = [nm_class].pack('H*')
        append_slice bytes, class_bytes

        collection_bytes = collection.split('-').pack('H* H* H* H* H*')
        append_slice bytes, collection_bytes

        append_slice bytes, token_bytes
      end

      extra_bytes = [extra].pack('H*')
      append_slice bytes, extra_bytes

      @raw = bytes
      @hex = raw.unpack1('H*')
      @memo = Support::Base64.urlsafe_encode64 raw, padding: false

      self
    end

    def token_bytes
      token&.zero? ? ''.b : MixinBot.utils.pack_int(token)
    end

    def append_slice(buffer, bytes)
      raise InvalidNfoFormatError, 'NFO slice exceeds 128 bytes' if bytes.bytesize > 128

      buffer << bytes.bytesize << bytes
    end

    private :token_bytes, :append_slice

    def decode
      @raw =
        if Support.present?(memo)
          Support::Base64.urlsafe_decode64 memo
        elsif Support.present?(hex)
          [hex].pack('H*')
        else
          raise InvalidNfoFormatError, 'memo or hex is required'
        end

      @hex = raw.unpack1('H*') if Support.blank?(hex)
      @memo = Support::Base64.urlsafe_encode64 raw, padding: false if Support.blank?(memo)

      decode_bytes
      self
    end

    # Reads the memo through a {Utils::Cursor}; a memo that ends before every
    # field is read raises {InvalidNfoFormatError}.
    def decode_bytes
      cursor = MixinBot::Utils::Cursor.new(raw)

      _prefix = cursor.read(3)
      raise MixinBot::InvalidNfoFormatError, "NFO prefix #{_prefix}" if _prefix != prefix

      _version = cursor.read_uint8
      raise MixinBot::InvalidNfoFormatError, "NFO version #{prefix}" if _version != version

      hint = cursor.read_uint8
      if hint == 1
        @mask = cursor.read_uint64

        @chain = MixinBot::UUID.new(hex: cursor.read(16).unpack1('H*')).unpacked

        class_length = cursor.read_uint8
        @nm_class = cursor.read(class_length).unpack1('H*')

        collection_length = cursor.read_uint8
        @collection = MixinBot::UUID.new(hex: cursor.read(collection_length).unpack1('H*')).unpacked

        token_length = cursor.read_uint8
        @token = cursor.read_int(token_length)
      end

      extra_length = cursor.read_uint8
      @extra = cursor.read(extra_length).unpack1('H*')

      self
    rescue MixinBot::ArgumentError => e
      raise MixinBot::InvalidNfoFormatError, "truncated NFO memo: #{e.message}"
    end

    def to_h
      hash = {
        prefix:,
        version:,
        mask:,
        chain:,
        class: nm_class,
        collection:,
        token:,
        extra:,
        memo:,
        hex:
      }

      hash.each do |key, value|
        hash.delete key if Support.blank?(value)
      end

      hash
    end
  end
end

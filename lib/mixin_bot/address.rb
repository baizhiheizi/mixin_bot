# frozen_string_literal: true

module MixinBot
  MAIN_ADDRESS_PREFIX = 'XIN'
  MIX_ADDRESS_PREFIX = 'MIX'
  MIX_ADDRESS_VERSION = 2
  UUID_ADDRESS_LENGTH = 16
  MAIN_ADDRESS_LENGTH = 64

  class MixAddress
    attr_accessor :version, :uuid_members, :xin_members, :threshold, :address, :payload

    def self.parse(string)
      new(address: string)
    end

    def self.from_members(members:, threshold:)
      new(members:, threshold:)
    end

    def initialize(**args)
      args = MixinBot::Utils::Options.symbolize args

      if args[:address]
        @address = args[:address]
        decode
      elsif args[:payload]
        @payload = args[:payload]
        decode
      else
        @version = args[:version] || MIX_ADDRESS_VERSION

        if args.key?(:members)
          members = args[:members]
          raise ArgumentError, 'members should be an array of addresses' unless members.is_a?(Array) && members.all?(String)

          @xin_members, @uuid_members = members.partition do |member|
            member.start_with?(MAIN_ADDRESS_PREFIX)
          end
        else
          @uuid_members = args[:uuid_members] || []
          @xin_members = args[:xin_members] || []
        end

        @uuid_members = @uuid_members.map { |member| MixinBot.utils.normalize_uuid_member(member) } if @uuid_members.is_a?(Array)
        @threshold = args[:threshold]
        encode
      end

      raise ArgumentError, 'invalid address' unless valid?
    end

    def valid?
      Support.present?(address) && (Support.present?(uuid_members) || Support.present?(xin_members)) && Support.present?(threshold)
    end

    def to_safe_recipient(amount: nil)
      {
        members: uuid_members + xin_members,
        threshold:,
        amount:,
        mix_address: address
      }
    end

    def request_or_generate_ghost_keys(output_index = 0, api: MixinBot.api, trace_id: nil, spend_key: nil)
      if Support.present?(xin_members)
        MixinBot.utils.generate_xin_ghost_keys(xin_members, output_index, trace_id:, spend_key:)
      else
        hint = Support.present?(trace_id) ? MixinBot.utils.safe_ghost_hint(trace_id, output_index) : SecureRandom.uuid
        api.create_safe_keys(
          { receivers: (uuid_members + xin_members).sort, index: output_index, hint: }
        )['data'].first
      end
    end

    def encode
      raise ArgumentError, 'members should be an array' unless uuid_members.is_a?(Array) && xin_members.is_a?(Array)
      raise ArgumentError, 'cannot mix UUID and XIN members' if Support.present?(uuid_members) && Support.present?(xin_members)

      member_count = uuid_members.length + xin_members.length
      validate_header(member_count, xin: Support.present?(xin_members))

      payload = [version, threshold, member_count].pack('C*')
      uuid_members.each do |member|
        valid = member.is_a?(String) && member.match?(/\A(?:\h{32}|\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/)
        raise ArgumentError, 'invalid member UUID' unless valid

        payload << MixinBot::UUID.new(hex: member).packed
      end
      xin_members.each { |member| payload << MainAddress.new(address: member).public_key }
      self.payload = payload

      checksum = MixinBot.utils.sha3_256(MIX_ADDRESS_PREFIX + payload)
      data = MixinBot::Utils::Base58.encode(payload + checksum[0...4])
      self.address = "#{MIX_ADDRESS_PREFIX}#{data}"

      address
    end

    # Fills {#version}, {#threshold} and the member lists from {#address} or
    # {#payload}. Everything after the three header bytes is either
    # +members_count+ UUID members or XIN members of 64 bytes each.
    def decode
      if Support.present?(address)
        raise ArgumentError, 'invalid address' unless address&.start_with? MIX_ADDRESS_PREFIX

        data = MixinBot::Utils::Base58.decode(address[MIX_ADDRESS_PREFIX.length..])
        raise ArgumentError, 'invalid address, length invalid' if data.length < 3 + 16 + 4

        self.payload = data[...-4]
        checksum = MixinBot.utils.sha3_256(MIX_ADDRESS_PREFIX + payload)[0...4]
        raise ArgumentError, 'invalid address, checksum invalid' unless checksum == data[-4..]
      else
        checksum = MixinBot.utils.sha3_256(MIX_ADDRESS_PREFIX + payload)[0...4]
        data = MixinBot::Utils::Base58.encode(payload + checksum)
        self.address = "#{MIX_ADDRESS_PREFIX}#{data}"
      end

      raise ArgumentError, 'invalid address, length invalid' if payload.bytesize < 3

      self.version = payload.getbyte(0)
      self.threshold = payload.getbyte(1)
      members_count = payload.getbyte(2)
      members = payload.byteslice(3..)
      xin = members.bytesize == members_count * MAIN_ADDRESS_LENGTH
      validate_header(members_count, xin:)
      if xin
        self.xin_members = Array.new(members_count) do |index|
          key = members.byteslice(index * MAIN_ADDRESS_LENGTH, MAIN_ADDRESS_LENGTH)
          MainAddress.new(public_key: key).address
        end
        self.uuid_members = []
      elsif members.bytesize == members_count * UUID_ADDRESS_LENGTH
        self.uuid_members = Array.new(members_count) do |index|
          MixinBot::UUID.new(raw: members.byteslice(index * UUID_ADDRESS_LENGTH, UUID_ADDRESS_LENGTH)).unpacked
        end
        self.xin_members = []
      else
        raise ArgumentError, 'invalid address, member length invalid'
      end
    end

    private

    def validate_header(member_count, xin:)
      raise ArgumentError, 'invalid address version' unless version == MIX_ADDRESS_VERSION
      raise ArgumentError, 'invalid address member count' unless member_count.between?(1, 64)

      # Kernel storage uses a sparse XIN threshold of 64 with a single key.
      return if threshold.is_a?(Integer) && threshold.between?(1, xin ? 255 : member_count)

      raise ArgumentError, 'invalid address threshold'
    end
  end

  class MainAddress
    # Only fully validated public addresses enter this bounded FIFO. Encoding
    # accepts arbitrary 64-byte strings, so it must never populate this cache.
    VALIDATED_KEYS = {} # rubocop:disable Style/MutableConstant -- mutations are guarded by VALIDATED_KEYS_LOCK
    VALIDATED_KEYS_LOCK = Mutex.new
    VALIDATED_KEYS_LIMIT = 256
    private_constant :VALIDATED_KEYS, :VALIDATED_KEYS_LOCK, :VALIDATED_KEYS_LIMIT

    STORAGE_ADDRESS = 'XINSwYaJPnKiwBWqXm4i3e3My9GKguReMRyB1sRSexeHcQ7V66RWsicAiR2dokcQ5kiJsfY5QbEjTcqRQRCxkEyENBaz4AeB'

    attr_accessor :public_key, :address

    def initialize(**args)
      if args[:address]
        @address = args[:address]
        decode
      else
        @public_key = args[:public_key]
        encode
      end
    end

    def encode
      raise ArgumentError, 'invalid XIN public key length' unless public_key.is_a?(String) && public_key.bytesize == MAIN_ADDRESS_LENGTH

      msg = MAIN_ADDRESS_PREFIX + public_key
      checksum = MixinBot.utils.sha3_256 msg
      data = public_key + checksum[0...4]
      base58 = MixinBot::Utils::Base58.encode data
      self.address = "#{MAIN_ADDRESS_PREFIX}#{base58}"

      address
    end

    def decode
      # Snapshot mutable input before validating so the cache key always
      # describes the exact bytes checked, even if another thread edits it.
      source = String.new(address).freeze
      raise ArgumentError, 'invalid address' unless source.start_with? MAIN_ADDRESS_PREFIX

      cached = VALIDATED_KEYS_LOCK.synchronize { VALIDATED_KEYS[source] }
      return self.public_key = cached.dup if cached

      data = MixinBot::Utils::Base58.decode(source[MAIN_ADDRESS_PREFIX.length..])
      raise ArgumentError, 'invalid XIN address length' unless data.bytesize == MAIN_ADDRESS_LENGTH + 4

      payload = data[...-4]

      msg = MAIN_ADDRESS_PREFIX + payload
      checksum = MixinBot.utils.sha3_256 msg

      raise ArgumentError, 'invalid address' unless checksum[0...4] == data[-4..]

      validate_public_key(payload)
      VALIDATED_KEYS_LOCK.synchronize do
        VALIDATED_KEYS.shift if VALIDATED_KEYS.size >= VALIDATED_KEYS_LIMIT
        VALIDATED_KEYS[source] = payload.dup.freeze
      end
      self.public_key = payload
    end

    def self.burning_address
      seed = "\0" * 64

      digest1 = MixinBot.utils.sha3_256 seed
      digest2 = MixinBot.utils.sha3_256 digest1
      src = digest1 + digest2

      spend_key = MixinBot::Utils.shared_public_key(seed)
      view_key = MixinBot::Utils.shared_public_key(src)

      new(public_key: spend_key + view_key)
    end

    private

    def validate_public_key(key)
      valid = key.is_a?(String) && key.bytesize == MAIN_ADDRESS_LENGTH &&
              MixinBot.utils.valid_xin_point?(key.byteslice(0, 32)) &&
              MixinBot.utils.valid_xin_point?(key.byteslice(32, 32))
      raise ArgumentError, 'invalid XIN public key' unless valid
    end
  end
end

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

        if args[:members].present?
          @xin_members, @uuid_members = args[:members].partition do |member|
            member.start_with?(MAIN_ADDRESS_PREFIX)
          end
        else
          @uuid_members = args[:uuid_members] || []
          @xin_members = args[:xin_members] || []
        end

        @uuid_members = @uuid_members.sort
        @xin_members = @xin_members.sort

        @threshold = args[:threshold]
        encode
      end

      raise ArgumentError, 'invalid address' unless valid?
    end

    def valid?
      address.present? && (uuid_members.present? || xin_members.present?) && threshold.present?
    end

    def to_safe_recipient
      {
        members: uuid_members + xin_members,
        threshold:,
        amount:,
        mix_address: address
      }
    end

    def request_or_generate_ghost_keys(output_index = 0, api: MixinBot.api)
      if xin_members.present?
        key = MixinBot.utils.ed25519_keypair
        gk = { 'mask' => key[0].unpack1('H*'), 'keys' => [] }
        xin_members.each do |member|
          payload = MixinBot.utils.parse_main_address(member)
          spend_key = payload[0...32]
          view_key = payload[-32..]
          ghost = MixinBot.utils.derive_ghost_public_key(key[1], view_key, spend_key, output_index)
          gk['keys'] << ghost.unpack1('H*')
        end
        gk
      else
        hint = SecureRandom.uuid
        api.create_safe_keys(
          { receivers: (uuid_members + xin_members).sort, index: output_index, hint: }
        )['data'].first
      end
    end

    def encode
      raise ArgumentError, 'members should be an array' unless uuid_members.is_a?(Array) || xin_members.is_a?(Array)
      raise ArgumentError, 'members should not be empty' if uuid_members.empty? && xin_members.empty?
      raise ArgumentError, 'members length should less than 256' if uuid_members.length + xin_members.length > 255

      member_count = uuid_members.length + xin_members.length
      # UUID mix (Go NewUUIDMixAddress): threshold must be in 1..len(members).
      # XIN-only mix (Go NewMainnetMixAddress): threshold may exceed member count (sparse), e.g. storage 1-of-64 style.
      if uuid_members.present? && xin_members.empty?
        raise ArgumentError, "invalid threshold: #{threshold}" unless threshold.positive? && threshold <= member_count
      elsif xin_members.present? && uuid_members.empty?
        raise ArgumentError, "invalid threshold: #{threshold}" unless threshold.positive?
        raise ArgumentError, 'too many XIN members' if member_count > 64
      elsif threshold > member_count
        raise ArgumentError, "invalid threshold: #{threshold}"
      end

      payload = [version, threshold, member_count].pack('C*')
      uuid_members.each do |member|
        packed = MixinBot::UUID.new(hex: member).packed
        # a blank member would leave the payload short of what its count says
        raise ArgumentError, 'invalid member: blank UUID' unless packed

        payload << packed
      end
      xin_members.each { |member| payload << MainAddress.new(address: member).public_key }
      self.payload = payload

      checksum = SHA3::Digest::SHA3_256.digest(MIX_ADDRESS_PREFIX + payload)
      data = MixinBot::Utils::Base58.encode(payload + checksum[0...4])
      self.address = "#{MIX_ADDRESS_PREFIX}#{data}"

      address
    end

    # Fills {#version}, {#threshold} and the member lists from {#address} or
    # {#payload}. Everything after the three header bytes is either
    # {#members_count} UUID members or XIN members of 64 bytes each.
    def decode
      if address.present?
        raise ArgumentError, 'invalid address' unless address&.start_with? MIX_ADDRESS_PREFIX

        data = MixinBot::Utils::Base58.decode(address[MIX_ADDRESS_PREFIX.length..])
        raise ArgumentError, 'invalid address, length invalid' if data.length < 3 + 16 + 4

        self.payload = data[...-4]
        checksum = SHA3::Digest::SHA3_256.digest(MIX_ADDRESS_PREFIX + payload)[0...4]
        raise ArgumentError, 'invalid address, checksum invalid' unless checksum == data[-4..]
      else
        checksum = SHA3::Digest::SHA3_256.digest(MIX_ADDRESS_PREFIX + payload)[0...4]
        data = MixinBot::Utils::Base58.encode(payload + checksum)
        self.address = "#{MIX_ADDRESS_PREFIX}#{data}"
      end

      self.version = payload.getbyte(0)
      raise ArgumentError, 'invalid address, version invalid' unless version.is_a?(Integer)

      self.threshold = payload.getbyte(1)
      raise ArgumentError, 'invalid address, threshold invalid' unless threshold.is_a?(Integer)

      members_count = payload.getbyte(2)
      raise ArgumentError, 'invalid address, members count invalid' unless members_count.is_a?(Integer)

      members = payload[3..] || ''.b
      if members.bytesize == members_count * UUID_ADDRESS_LENGTH
        self.uuid_members = Array.new(members_count) do |index|
          MixinBot::UUID.new(raw: members.byteslice(index * UUID_ADDRESS_LENGTH, UUID_ADDRESS_LENGTH)).unpacked
        end
        self.xin_members = []
      else
        # as each_slice(64) did, a last member cut short by the payload is kept
        xin_members = Array.new((members.bytesize + MAIN_ADDRESS_LENGTH - 1) / MAIN_ADDRESS_LENGTH) do |index|
          MainAddress.new(public_key: members.byteslice(index * MAIN_ADDRESS_LENGTH, MAIN_ADDRESS_LENGTH)).address
        end
        self.xin_members = xin_members
        self.uuid_members = []
      end
    end
  end

  class MainAddress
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
      msg = MAIN_ADDRESS_PREFIX + public_key
      checksum = SHA3::Digest::SHA3_256.digest msg
      data = public_key + checksum[0...4]
      base58 = MixinBot::Utils::Base58.encode data
      self.address = "#{MAIN_ADDRESS_PREFIX}#{base58}"

      address
    end

    def decode
      raise ArgumentError, 'invalid address' unless address.start_with? MAIN_ADDRESS_PREFIX

      data = MixinBot::Utils::Base58.decode(address[MAIN_ADDRESS_PREFIX.length..])

      payload = data[...-4]

      msg = MAIN_ADDRESS_PREFIX + payload
      checksum = SHA3::Digest::SHA3_256.digest msg

      raise ArgumentError, 'invalid address' unless checksum[0...4] == data[-4..]

      self.public_key = payload

      public_key
    end

    def self.burning_address
      seed = "\0" * 64

      digest1 = SHA3::Digest::SHA3_256.digest seed
      digest2 = SHA3::Digest::SHA3_256.digest digest1
      src = digest1 + digest2

      spend_key = MixinBot::Utils.shared_public_key(seed)
      view_key = MixinBot::Utils.shared_public_key(src)

      MainAddress.new(public_key: spend_key + view_key)
    end
  end
end

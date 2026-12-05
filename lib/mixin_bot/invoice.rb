# frozen_string_literal: true

module MixinBot
  class Invoice
    INVOICE_PREFIX = 'MIN'
    INVOICE_VERSION = 0x00

    attr_accessor :version, :recipient, :entries, :address

    def initialize(**args)
      args = MixinBot::Utils::Options.symbolize args

      if args[:address]
        @address = args[:address]
        decode
      else
        @version = args[:version] || INVOICE_VERSION
        @recipient = args[:recipient]
        @entries = args[:entries] || []
        encode
      end
    end

    def to_hash
      {
        version:,
        address:,
        recipient: recipient.address,
        entries: entries.map(&:to_hash)
      }
    end

    def encode
      # Start with empty payload
      payload = +''.b

      # Add version
      payload << MixinBot.utils.pack_int(version)

      # Add recipient - ensure we're using the raw payload bytes
      recipient_bytes = recipient.payload
      recipient_bytes = recipient_bytes.pack('C*') unless recipient_bytes.is_a?(String)
      payload << MixinBot.utils.pack_uint16(recipient_bytes.bytesize)
      payload << recipient_bytes

      # Add entries
      payload << MixinBot.utils.pack_int(entries.size)
      entries.each do |entry|
        entry.encode_to payload
      end

      # Calculate checksum
      checksum = SHA3::Digest::SHA3_256.digest(INVOICE_PREFIX + payload)[0...4]

      # Combine everything and encode to base64
      self.address = INVOICE_PREFIX + Base64.urlsafe_encode64(payload + checksum, padding: false)
    end

    # Reads the payload through a {Utils::Cursor}; a payload that ends before
    # every field is read raises {InvalidInvoiceFormatError}.
    def decode
      prefix = address[0..2]
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice prefix' unless prefix == INVOICE_PREFIX

      data = Base64.urlsafe_decode64(address[3..])
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice payload size' if data.size < 3 + 23 + 1

      payload = data[...-4]
      checksum = SHA3::Digest::SHA3_256.digest(INVOICE_PREFIX + payload)[0...4]
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice checksum' unless checksum == data[-4..]

      cursor = MixinBot::Utils::Cursor.new(payload)

      # Read version
      self.version = cursor.read_int(1)
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice version' unless version == INVOICE_VERSION

      # Read recipient with proper size handling
      recipient_size = cursor.read_uint16
      self.recipient = MixinBot::MixAddress.new(payload: cursor.read(recipient_size))

      # decode entries
      entries_size = cursor.read_int(1)
      entries = []
      entries_size.times do
        next if cursor.empty?

        entries << InvoiceEntry.decode_from(cursor)
      end

      self.entries = entries
    rescue MixinBot::ArgumentError => e
      raise MixinBot::InvalidInvoiceFormatError, "invalid invoice payload: #{e.message}"
    end
  end

  class InvoiceEntry
    attr_accessor :trace_id, :asset_id, :amount, :extra, :index_references, :hash_references

    def initialize(**args)
      args = MixinBot::Utils::Options.symbolize args

      @trace_id = args[:trace_id]
      @asset_id = args[:asset_id]
      @amount = args[:amount].to_d
      @extra = args[:extra]
      @index_references = args[:index_references]
      @hash_references = args[:hash_references]
    end

    ##
    # This entry's wire bytes as an Array of bytes.
    #
    # @return [Array<Integer>]
    #
    def encode
      encode_to(+''.b).bytes
    end

    ##
    # Appends this entry's wire bytes to +buffer+.
    #
    # @param buffer [String] binary String to append to
    # @return [String] +buffer+
    #
    def encode_to(buffer)
      buffer << MixinBot::UUID.new(hex: trace_id).packed
      buffer << MixinBot::UUID.new(hex: asset_id).packed

      amount_string = amount.to_d.to_s('F')
      buffer << MixinBot.utils.pack_int(amount_string.bytesize)
      buffer << amount_string

      buffer << MixinBot.utils.pack_uint16(extra.bytesize)
      buffer << extra.b

      references_count = (index_references || []).size + (hash_references || []).size
      buffer << MixinBot.utils.pack_int(references_count)

      index_references&.each do |index|
        buffer << MixinBot.utils.pack_int(1)
        buffer << MixinBot.utils.pack_int(index)
      end

      hash_references&.each do |hash|
        buffer << MixinBot.utils.pack_int(0)
        buffer << [hash].pack('H*')
      end

      buffer
    end

    ##
    # Reads one entry from +cursor+.
    #
    # @param cursor [MixinBot::Utils::Cursor]
    # @return [InvoiceEntry]
    #
    def self.decode_from(cursor)
      trace_id = MixinBot::UUID.new(raw: cursor.read(16)).unpacked
      asset_id = MixinBot::UUID.new(raw: cursor.read(16)).unpacked

      amount_size = cursor.read_int(1)
      amount = cursor.read(amount_size).to_d

      extra_size = cursor.read_int(2)
      extra = cursor.read(extra_size)

      references_count = cursor.read_int(1)
      hash_references = []
      index_references = []

      references_count.times do
        rv = cursor.read_int(1)
        case rv
        when 0
          hash_references << cursor.read(32).unpack1('H*')
        when 1
          index_references << cursor.read_int(1)
        else
          raise MixinBot::InvalidInvoiceFormatError, "invalid invoice reference type: #{rv}"
        end
      end

      new(trace_id:, asset_id:, amount:, extra:, index_references:, hash_references:)
    end

    def to_hash
      {
        trace_id:,
        asset_id:,
        amount:,
        extra:,
        index_references:,
        hash_references:
      }
    end
  end
end

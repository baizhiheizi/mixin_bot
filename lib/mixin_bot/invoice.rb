# frozen_string_literal: true

module MixinBot
  class Invoice
    INVOICE_PREFIX = 'MIN'
    INVOICE_VERSION = 0x00
    MAX_RECIPIENT_BYTES = 1024
    MAX_ENTRIES = 128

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
      raise InvalidInvoiceFormatError, 'invalid invoice version' unless version == INVOICE_VERSION

      payload = +''.b << version
      recipient_bytes = recipient.payload
      recipient_bytes = recipient_bytes.pack('C*') unless recipient_bytes.is_a?(String)
      raise InvalidInvoiceFormatError, 'invoice recipient is too large' if recipient_bytes.bytesize > MAX_RECIPIENT_BYTES

      payload << MixinBot.utils.pack_uint16(recipient_bytes.bytesize)
      payload << recipient_bytes

      raise InvalidInvoiceFormatError, 'too many invoice entries' if entries.size > MAX_ENTRIES

      payload << entries.size
      entries.each_with_index do |entry, index|
        entry.validate_index_references(index)
        entry.encode_to payload
      end

      # Calculate checksum
      checksum = MixinBot.utils.sha3_256(INVOICE_PREFIX + payload)[0...4]

      # Combine everything and encode to base64
      self.address = INVOICE_PREFIX + Support::Base64.urlsafe_encode64(payload + checksum, padding: false)
    end

    # Reads the payload through a {Utils::Cursor}; a payload that ends before
    # every field is read raises {InvalidInvoiceFormatError}.
    def decode
      prefix = address[0..2]
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice prefix' unless prefix == INVOICE_PREFIX

      data = Support::Base64.urlsafe_decode64(address[3..])
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice payload size' if data.size < 3 + 23 + 1

      payload = data[...-4]
      checksum = MixinBot.utils.sha3_256(INVOICE_PREFIX + payload)[0...4]
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice checksum' unless checksum == data[-4..]

      cursor = MixinBot::Utils::Cursor.new(payload)

      # Read version
      self.version = cursor.read_int(1)
      raise MixinBot::InvalidInvoiceFormatError, 'invalid invoice version' unless version == INVOICE_VERSION

      # Read recipient with proper size handling
      recipient_size = cursor.read_uint16
      raise InvalidInvoiceFormatError, 'invoice recipient is too large' if recipient_size > MAX_RECIPIENT_BYTES

      self.recipient = MixinBot::MixAddress.new(payload: cursor.read(recipient_size))

      entries_size = cursor.read_uint8
      raise InvalidInvoiceFormatError, 'too many invoice entries' if entries_size > MAX_ENTRIES

      self.entries = Array.new(entries_size) do |index|
        entry = InvoiceEntry.decode_from(cursor)
        entry.validate_index_references(index)
        entry
      end
      raise InvalidInvoiceFormatError, 'trailing invoice bytes' unless cursor.empty?

      entries
    rescue MixinBot::ArgumentError, ::ArgumentError => e
      raise MixinBot::InvalidInvoiceFormatError, "invalid invoice payload: #{e.message}"
    end
  end

  class InvoiceEntry
    MAX_REFERENCES = 16
    MAX_AMOUNT_BYTES = 128
    attr_accessor :trace_id, :asset_id, :amount, :extra, :index_references, :hash_references

    def initialize(**args)
      args = MixinBot::Utils::Options.symbolize args

      @trace_id = args[:trace_id]
      @asset_id = args[:asset_id]
      @amount = BigDecimal(args[:amount].to_s, exception: false)
      raise InvalidInvoiceFormatError, 'invalid invoice amount' unless @amount&.finite? && !@amount.negative?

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
      [trace_id, asset_id].each do |id|
        unless id.is_a?(String) && id.match?(/\A(?:\h{32}|\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/)
          raise InvalidInvoiceFormatError, 'invalid invoice entry UUID'
        end

        buffer << MixinBot::UUID.new(hex: id).packed
      end

      whole, fraction = MixinBot.utils.safe_amount(amount).split('.', 2)
      amount_string = "#{whole}.#{fraction.to_s.ljust(8, '0')}"
      raise InvalidInvoiceFormatError, 'invoice amount is too large' if amount_string.bytesize > MAX_AMOUNT_BYTES

      buffer << amount_string.bytesize << amount_string

      raise InvalidInvoiceFormatError, 'invoice extra is too large' if extra.bytesize > 65_535

      buffer << MixinBot.utils.pack_uint16(extra.bytesize)
      buffer << extra.b

      references_count = (index_references || []).size + (hash_references || []).size
      raise InvalidInvoiceFormatError, 'too many invoice references' if references_count > MAX_REFERENCES

      validate_index_references(256)
      buffer << references_count

      index_references&.each do |index|
        buffer << 1 << index
      end

      hash_references&.each do |hash|
        raise InvalidInvoiceFormatError, 'invalid invoice hash reference' unless hash.is_a?(String) && hash.match?(/\A\h{64}\z/)

        buffer << 0
        buffer << [hash].pack('H*')
      end

      buffer
    end

    def validate_index_references(entry_index)
      return if (index_references || []).all? { |reference| reference.is_a?(Integer) && reference.between?(0, entry_index - 1) }

      raise InvalidInvoiceFormatError, 'invoice index reference must point to a previous entry'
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

      amount_size = cursor.read_uint8
      raise InvalidInvoiceFormatError, 'invalid invoice amount size' unless amount_size.between?(1, MAX_AMOUNT_BYTES)

      amount = BigDecimal(cursor.read(amount_size), exception: false)
      raise InvalidInvoiceFormatError, 'invalid invoice amount' unless amount&.finite? && !amount.negative?

      extra_size = cursor.read_uint16
      extra = cursor.read(extra_size)

      references_count = cursor.read_uint8
      raise InvalidInvoiceFormatError, 'too many invoice references' if references_count > MAX_REFERENCES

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

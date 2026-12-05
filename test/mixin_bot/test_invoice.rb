# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestInvoice < Minitest::Test
    def setup
      @invoice_address = 'MINAABzAgQHZ6h4KBj1RqG2zMcql6d8Q8lKyI9GcTl2tgoJBk8YEejG0McoJiRCm44N2dGbZZL6Z6h4KBj1RqG2zMcql6d8Q8lKyI9GcTl2tgoJBk8YEejG0McoJiRCm44N2dGbZZL6Z6h4KBj1RqG2zMcql6d8QwJ3LmvvO_9PzJh9Kbr8p01jxtDHKCYkQpuODdnRm2WS-gowLjEyMzQ1Njc4AAlleHRyYSBvbmUBAH7Pn8Sf9NLjZCS45T5nrtjMTp0I18vcp9i9sVPtL83eNVLRFrKdTXKbJDyjsuD5wkPWHc3kE0UNgLgQHV6QM1cKMC4yMzM0NTY3OAAJZXh0cmEgdHdvAgEAAEpfecdoclJMakqBsXQzhYTnkPCfsFnDnPKolN4bPDHGTTpvYA'
      @recipient_address = 'MIX4fwusRK88p5GexHWddUQuYJbKMJTAuBvhudgahRXKndvaM8FdPHS2Hgeo7DQxNVoSkKSEDyZeD8TYBhiwiea9PvCzay1A9Vx1C2nugc4iAmhwLGGv4h3GnABeCXHTwWEto9wEe1MWB49jLzy3nuoM81tqE2XnLvUWv'

      @invoice_entry_one = MixinBot::InvoiceEntry.new(
        trace_id: '772e6bef-3bff-4fcc-987d-29bafca74d63',
        asset_id: 'c6d0c728-2624-429b-8e0d-d9d19b6592fa',
        amount: 0.12345678,
        extra: 'extra one',
        index_references: [],
        hash_references: ['7ecf9fc49ff4d2e36424b8e53e67aed8cc4e9d08d7cbdca7d8bdb153ed2fcdde']
      )

      @invoice_entry_two = MixinBot::InvoiceEntry.new(
        trace_id: '3552d116-b29d-4d72-9b24-3ca3b2e0f9c2',
        asset_id: '43d61dcd-e413-450d-80b8-101d5e903357',
        amount: 0.23345678,
        extra: 'extra two',
        index_references: [0],
        hash_references: ['4a5f79c76872524c6a4a81b174338584e790f09fb059c39cf2a894de1b3c31c6']
      )
    end

    def test_decode_invoice
      invoice = MixinBot::Invoice.new(address: @invoice_address)

      assert_equal invoice.version, 0
      assert_equal invoice.entries.size, 2

      assert_equal invoice.recipient.address, @recipient_address

      assert_equal invoice.entries[0].trace_id, @invoice_entry_one.trace_id
      assert_equal invoice.entries[0].asset_id, @invoice_entry_one.asset_id
      assert_equal invoice.entries[0].amount, @invoice_entry_one.amount
      assert_equal invoice.entries[0].extra, @invoice_entry_one.extra
      assert_equal invoice.entries[0].index_references, @invoice_entry_one.index_references
      assert_equal invoice.entries[0].hash_references, @invoice_entry_one.hash_references

      assert_equal invoice.entries[1].trace_id, @invoice_entry_two.trace_id
      assert_equal invoice.entries[1].asset_id, @invoice_entry_two.asset_id
      assert_equal invoice.entries[1].amount, @invoice_entry_two.amount
      assert_equal invoice.entries[1].extra, @invoice_entry_two.extra
      assert_equal invoice.entries[1].index_references, @invoice_entry_two.index_references
      assert_equal invoice.entries[1].hash_references, @invoice_entry_two.hash_references
    end

    def test_encode_invoice
      invoice = MixinBot::Invoice.new(
        recipient: MixinBot::MixAddress.new(address: @recipient_address),
        entries: [@invoice_entry_one, @invoice_entry_two]
      )

      assert_equal invoice.version, 0
      assert_equal invoice.entries.size, 2

      assert_equal invoice.address, @invoice_address

      assert_equal invoice.entries[0].trace_id, @invoice_entry_one.trace_id
      assert_equal invoice.entries[0].asset_id, @invoice_entry_one.asset_id
      assert_equal invoice.entries[0].amount, @invoice_entry_one.amount
      assert_equal invoice.entries[0].extra, @invoice_entry_one.extra
      assert_equal invoice.entries[0].index_references, @invoice_entry_one.index_references
      assert_equal invoice.entries[0].hash_references, @invoice_entry_one.hash_references

      assert_equal invoice.entries[1].trace_id, @invoice_entry_two.trace_id
      assert_equal invoice.entries[1].asset_id, @invoice_entry_two.asset_id
      assert_equal invoice.entries[1].amount, @invoice_entry_two.amount
      assert_equal invoice.entries[1].extra, @invoice_entry_two.extra
      assert_equal invoice.entries[1].index_references, @invoice_entry_two.index_references
      assert_equal invoice.entries[1].hash_references, @invoice_entry_two.hash_references
    end

    def test_entry_encode_keeps_returning_an_array_of_bytes
      binary = @invoice_entry_two.encode_to(+''.b)

      assert_equal Encoding::ASCII_8BIT, binary.encoding
      assert_equal @invoice_entry_two.encode, binary.bytes
      assert_equal @invoice_entry_one.encode, @invoice_entry_one.encode_to(+''.b).bytes
    end

    def test_cut_short_payload_with_a_valid_checksum_raises_invalid_invoice_format
      invoice = MixinBot::Invoice.new(
        recipient: MixinBot::MixAddress.new(address: @recipient_address),
        entries: [@invoice_entry_one, @invoice_entry_two]
      )
      payload = Base64.urlsafe_decode64(invoice.address[3..])[...-4]
      after_entries_count = 1 + 2 + invoice.recipient.payload.bytesize + 1

      # an invoice may still end between entries
      assert_equal [], MixinBot::Invoice.new(address: invoice_address(payload.byteslice(0, after_entries_count))).entries
      after_first_entry = after_entries_count + @invoice_entry_one.encode_to(+''.b).bytesize

      assert_equal [@invoice_entry_one.trace_id], MixinBot::Invoice.new(address: invoice_address(payload.byteslice(0, after_first_entry)))
                                                                   .entries.map(&:trace_id)

      ((1...payload.bytesize).to_a - [after_entries_count, after_first_entry]).each do |cut|
        address = invoice_address(payload.byteslice(0, cut))

        assert_raises(MixinBot::InvalidInvoiceFormatError, "payload cut to #{cut} bytes") { MixinBot::Invoice.new(address:) }
      end
    end

    def test_unknown_reference_type_raises_invalid_invoice_format
      payload = +''.b
      payload << MixinBot.utils.pack_int(MixinBot::Invoice::INVOICE_VERSION)
      recipient = MixinBot::MixAddress.new(address: @recipient_address).payload
      payload << MixinBot.utils.pack_uint16(recipient.bytesize)
      payload << recipient
      payload << MixinBot.utils.pack_int(1) # one entry
      payload << MixinBot::UUID.new(hex: @invoice_entry_one.trace_id).packed
      payload << MixinBot::UUID.new(hex: @invoice_entry_one.asset_id).packed
      payload << MixinBot.utils.pack_int(3)
      payload << '0.5'
      payload << MixinBot.utils.pack_uint16(0) # no extra
      payload << MixinBot.utils.pack_int(1) # one reference
      payload << MixinBot.utils.pack_int(9) # of an unknown type

      error = assert_raises(MixinBot::InvalidInvoiceFormatError) { MixinBot::Invoice.new(address: invoice_address(payload)) }

      assert_equal 'invalid invoice reference type: 9', error.message
    end

    def test_options_accept_string_keys
      entry = MixinBot::InvoiceEntry.new(
        'trace_id' => @invoice_entry_one.trace_id, 'asset_id' => @invoice_entry_one.asset_id, 'amount' => '0.5', 'extra' => 'x'
      )
      invoice = MixinBot::Invoice.new('recipient' => MixinBot::MixAddress.new('address' => @recipient_address), 'entries' => [entry])

      assert_equal [entry.trace_id], MixinBot::Invoice.new('address' => invoice.address).entries.map(&:trace_id)
    end

    private

    def invoice_address(payload)
      checksum = SHA3::Digest::SHA3_256.digest(MixinBot::Invoice::INVOICE_PREFIX + payload)[0...4]
      MixinBot::Invoice::INVOICE_PREFIX + Base64.urlsafe_encode64(payload + checksum, padding: false)
    end
  end
end

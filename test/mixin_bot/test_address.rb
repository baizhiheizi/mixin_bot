# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestAddress < Minitest::Test
    def setup
      @burning_address = 'XIN8b7CsqwqaBP7576hvWzo7uDgbU9TB5KGU4jdgYpQTi2qrQGpBtrW49ENQiLGNrYU45e2wwKRD7dEUPtuaJYps2jbR4dH'
    end

    def test_encode_mix_address
      mix_address = MixinBot::MixAddress.new(
        members: [TEST_UID],
        threshold: 1
      )
      assert_equal mix_address.address, 'MIX3QEezkMEfKTnofT28SBMW6MftV3WSRF'
      assert_equal mix_address.uuid_members, [TEST_UID]
      assert_equal mix_address.xin_members, []
      assert_equal mix_address.threshold, 1
    end

    def test_decode_mix_address
      mix_address = MixinBot::MixAddress.new(address: 'MIX3QEezkMEfKTnofT28SBMW6MftV3WSRF')
      assert_equal mix_address.address, 'MIX3QEezkMEfKTnofT28SBMW6MftV3WSRF'
      assert_equal mix_address.uuid_members, [TEST_UID]
      assert_equal mix_address.xin_members, []
      assert_equal mix_address.threshold, 1
    end

    def test_mix_address_normalizes_uuid_member_format_preserving_order
      members = [TEST_UID_2.upcase.delete('-'), TEST_UID]
      mix_address = MixinBot::MixAddress.new(members:, threshold: 1)

      assert_equal [TEST_UID_2, TEST_UID], mix_address.uuid_members
      assert_equal MixinBot::MixAddress.new(members: [TEST_UID_2, TEST_UID], threshold: 1).address, mix_address.address
    end

    def test_mix_address_preserves_member_order
      mix_address = MixinBot::MixAddress.new(
        members: [TEST_UID, TEST_UID_2],
        threshold: 1
      )
      mix_address2 = MixinBot::MixAddress.new(
        members: [TEST_UID_2, TEST_UID],
        threshold: 1
      )
      refute_equal mix_address.address, mix_address2.address
      assert_equal [TEST_UID_2, TEST_UID], MixinBot::MixAddress.parse(mix_address2.address).uuid_members
    end

    def test_burning_address
      assert_equal MixinBot::MainAddress.burning_address.address, @burning_address
    end

    def test_decode_rejects_a_short_main_address
      address = 'XIN8L6RQuLGR92XLJpN9YeXermg5jAqLQbZnD8DAdovAg1hmB2FP'
      assert_raises(MixinBot::ArgumentError) { MixinBot::MainAddress.new(address:) }
    end

    def test_encode_and_decode_main_address
      address = MixinBot::MainAddress::STORAGE_ADDRESS
      public_key = MixinBot::MainAddress.new(address:).public_key

      main_address = MixinBot::MainAddress.new(public_key:)
      assert_equal main_address.address, address
    end

    def test_cached_xin_validation_is_isolated_from_mutable_inputs_and_results
      address = MixinBot::MainAddress::STORAGE_ADDRESS.dup
      expected = MixinBot.utils.parse_main_address(address).dup
      MixinBot.utils.parse_main_address(address).clear
      address[-1] = '1'

      assert_raises(MixinBot::ArgumentError) { MixinBot.utils.parse_main_address(address) }
      assert_equal expected, MixinBot.utils.parse_main_address(MixinBot::MainAddress::STORAGE_ADDRESS)
    end

    def test_options_accept_string_keys
      mix_address = MixinBot::MixAddress.new('members' => [TEST_UID], 'threshold' => 1)

      assert_equal 'MIX3QEezkMEfKTnofT28SBMW6MftV3WSRF', mix_address.address
      assert_equal [TEST_UID], MixinBot::MixAddress.new('address' => mix_address.address).uuid_members
    end

    def test_rejects_an_xin_address_with_an_invalid_point
      public_key = ("\0".b * 32) + ("\x03".b * 32)

      address = MixinBot::MainAddress.new(public_key:).address

      assert_equal 'XIN111111111111111111111111111111112Kw2XL8QVSQHwJYKpWLktaxtwKuz7iYF5pqcauUHpmctHfQQb', address
      assert_raises(MixinBot::ArgumentError) { MixinBot::MainAddress.new(address:) }
    end

    # It used to write an address whose member count no member list matched.
    def test_blank_uuid_member_is_rejected
      error = assert_raises(MixinBot::ArgumentError) { MixinBot::MixAddress.new(members: ['', TEST_UID], threshold: 1) }

      assert_equal 'invalid member UUID', error.message
    end

    def test_payload_shorter_than_its_header_is_rejected
      ['', "\x02".b, "\x02\x01".b].each do |payload|
        error = assert_raises(MixinBot::ArgumentError) { MixinBot::MixAddress.new(payload:) }

        assert_match(/invalid address/, error.message, payload.unpack1('H*'))
      end
    end

    def test_invalid_base58_digit_is_an_argument_error
      error = assert_raises(::ArgumentError) { MixinBot::MixAddress.new(address: 'MIX3QEezkMEfKTnofT28SBMW6MftV3WSRF0') }

      assert_equal 'Value passed not a valid Base58 String.', error.message
    end

    def test_to_safe_recipient_defaults_amount_to_nil
      mix_address = MixinBot::MixAddress.new(members: [TEST_UID], threshold: 1)

      assert_equal(
        {
          members: [TEST_UID],
          threshold: 1,
          amount: nil,
          mix_address: mix_address.address
        },
        mix_address.to_safe_recipient
      )
    end

    def test_to_safe_recipient_accepts_amount_keyword
      mix_address = MixinBot::MixAddress.new(members: [TEST_UID], threshold: 1)

      assert_equal(
        {
          members: [TEST_UID],
          threshold: 1,
          amount: '1.25',
          mix_address: mix_address.address
        },
        mix_address.to_safe_recipient(amount: '1.25')
      )
    end
  end
end

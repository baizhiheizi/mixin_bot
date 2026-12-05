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

    def test_members_order_do_not_affect_mix_address
      mix_address = MixinBot::MixAddress.new(
        members: [TEST_UID, TEST_UID_2],
        threshold: 1
      )
      mix_address2 = MixinBot::MixAddress.new(
        members: [TEST_UID_2, TEST_UID],
        threshold: 1
      )
      assert_equal mix_address.address, mix_address2.address
    end

    def test_burning_address
      assert_equal MixinBot::MainAddress.burning_address.address, @burning_address
    end

    def test_decode_main_address
      address = 'XIN8L6RQuLGR92XLJpN9YeXermg5jAqLQbZnD8DAdovAg1hmB2FP'
      public_key = Base64.urlsafe_decode64('EKRPniKZqVHyj-fq2HrdcQe1rsBVV9xKQKphpW18lds')
      main_address = MixinBot::MainAddress.new(address:)
      assert_equal main_address.public_key, public_key
    end

    def test_encode_and_decode_main_address
      address = 'XIN8L6RQuLGR92XLJpN9YeXermg5jAqLQbZnD8DAdovAg1hmB2FP'
      public_key = Base64.urlsafe_decode64('EKRPniKZqVHyj-fq2HrdcQe1rsBVV9xKQKphpW18lds')

      main_address = MixinBot::MainAddress.new(public_key:)
      assert_equal main_address.address, address
    end

    def test_options_accept_string_keys
      mix_address = MixinBot::MixAddress.new('members' => [TEST_UID], 'threshold' => 1)

      assert_equal 'MIX3QEezkMEfKTnofT28SBMW6MftV3WSRF', mix_address.address
      assert_equal [TEST_UID], MixinBot::MixAddress.new('address' => mix_address.address).uuid_members
    end

    def test_leading_zero_bytes_survive_a_round_trip
      public_key = ("\0".b * 32) + ("\x03".b * 32)

      address = MixinBot::MainAddress.new(public_key:).address

      assert_equal 'XIN111111111111111111111111111111112Kw2XL8QVSQHwJYKpWLktaxtwKuz7iYF5pqcauUHpmctHfQQb', address
      assert_equal public_key, MixinBot::MainAddress.new(address:).public_key
    end

    # It used to write an address whose member count no member list matched.
    def test_blank_uuid_member_is_rejected
      error = assert_raises(MixinBot::ArgumentError) { MixinBot::MixAddress.new(members: ['', TEST_UID], threshold: 1) }

      assert_equal 'invalid member: blank UUID', error.message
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
  end
end

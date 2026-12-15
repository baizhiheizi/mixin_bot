# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestTip < Minitest::Test
    def hex_digest(body)
      Digest::SHA256.digest(body).unpack1('H*')
    end

    def test_tip_body_hashes_with_sha256
      assert_equal hex_digest('TIP:VERIFY:ping'), MixinBot.api.tip_body('TIP:VERIFY:ping').unpack1('H*')
      assert_equal hex_digest(''), MixinBot.api.tip_body('').unpack1('H*')
      assert_equal hex_digest('42'), MixinBot.api.tip_body(42).unpack1('H*')
    end

    def test_tip_body_for_verify_zero_pads_to_32_digits
      body = MixinBot.api.tip_body_for_verify(1)
      assert_equal "TIP:VERIFY:#{'0' * 31}1", body
      assert_equal 43, body.length
    end

    def test_tip_body_for_verify_uses_supplied_timestamp
      timestamp = 1_700_000_000_000_000_000
      body = MixinBot.api.tip_body_for_verify(timestamp)
      assert_equal format('TIP:VERIFY:%032d', timestamp), body
    end

    def test_tip_body_for_verify_default_uses_nanosecond_precision
      now = Time.at(1_700_000_000, 123_456_789, :nsec)
      with_singleton_methods(Time, now: -> { now }) do
        assert_equal 'TIP:VERIFY:00000000000001700000000123456789', MixinBot.api.tip_body_for_verify
      end
    end

    def test_tip_body_for_withdrawal_create_hashes_fields_in_order
      body = MixinBot.api.tip_body_for_withdrawal_create('addr', '1', '0', 'trace', 'memo')
      assert_equal hex_digest('TIP:WITHDRAWAL:CREATE:addr10tracememo'), body.unpack1('H*')
    end

    def test_tip_body_for_transfer_hashes_fields_in_order
      body = MixinBot.api.tip_body_for_transfer('asset', 'user', '7', 'trace', 'hi')
      assert_equal hex_digest('TIP:TRANSFER:CREATE:assetuser7tracehi'), body.unpack1('H*')
    end

    def test_tip_body_for_raw_transaction_create_joins_receivers_array
      body = MixinBot.api.tip_body_for_raw_transaction_create(
        'asset', 'opponent', %w[r1 r2 r3], 2, '5', 'trace', 'memo'
      )
      assert_equal hex_digest('TIP:TRANSACTION:CREATE:assetopponentr1r2r325tracememo'), body.unpack1('H*')
    end

    def test_tip_body_for_phone_number_update
      body = MixinBot.api.tip_body_for_phone_number_update('verif', '123456')
      assert_equal hex_digest('TIP:PHONE:NUMBER:UPDATE:verif123456'), body.unpack1('H*')
    end

    def test_tip_body_for_emergency_contact_create
      body = MixinBot.api.tip_body_for_emergency_contact_create('verif', '654321')
      assert_equal hex_digest('TIP:EMERGENCY:CONTACT:CREATE:verif654321'), body.unpack1('H*')
    end

    def test_tip_body_for_address_add
      body = MixinBot.api.tip_body_for_address_add('asset', 'pub', 'tag', 'name')
      assert_equal hex_digest('TIP:ADDRESS:ADD:assetpubtagname'), body.unpack1('H*')
    end

    def test_tip_body_for_provisioning_update
      body = MixinBot.api.tip_body_for_provisioning_update('device', 'secret')
      assert_equal hex_digest('TIP:PROVISIONING:UPDATE:devicesecret'), body.unpack1('H*')
    end

    def test_tip_body_for_ownership_transfer
      body = MixinBot.api.tip_body_for_ownership_transfer('user-id')
      assert_equal hex_digest('TIP:APP:OWNERSHIP:TRANSFER:user-id'), body.unpack1('H*')
    end

    def test_tip_body_for_sequencer_register
      body = MixinBot.api.tip_body_for_sequencer_register('user-id', 'pub')
      assert_equal hex_digest('SEQUENCER:REGISTER:user-idpub'), body.unpack1('H*')
    end

    def test_tip_migrate_body
      pub_hex = 'aa' * 32
      expected = "#{pub_hex}0000000000000001"
      assert_equal expected, MixinBot.api.tip_migrate_body(pub_hex)
      assert_equal expected, MixinBot.api.tip_migrate_body([pub_hex].pack('H*'))
    end

    def test_encrypt_tip_pin_rejects_unknown_action
      assert_raises(ArgumentError) do
        MixinBot.api.encrypt_tip_pin('000000', 'NOT:A:REAL:ACTION:')
      end
    end

    def test_encrypt_tip_pin_accepts_documented_verify_action
      pin_key = OfflineConfig.session_private_key_hex
      encrypted = MixinBot.api.encrypt_tip_pin(pin_key, 'TIP:VERIFY:')
      refute_nil encrypted
      refute_empty encrypted
    end
  end
end

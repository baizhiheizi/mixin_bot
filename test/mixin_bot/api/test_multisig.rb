# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestMultisig < Minitest::Test
    include WebMock::API

    REQUEST_ID = '11259e74-1b6c-47dc-b08e-d3e4fe54fb74'
    RAW_HEX = '85a7abcdef' * 20
    ASSET_ID = '965e5c6e-434c-3fa9-b780-c50f43cd955c'

    # Two inputs that share the same senders (MixinBot.config.app_id) and threshold.
    # `create_multisig_raw_tx` requires every input to belong to the same senders
    # set and to use the same `receivers_threshold`; mismatched inputs cause
    # `build_safe_transaction` to raise before the raw transaction is encoded.
    SAMPLE_INPUTS = [
      {
        'transaction_hash' => 'ab' * 32,
        'output_index' => 0,
        'amount' => '0.5',
        'asset_id' => ASSET_ID,
        'receivers' => [MixinBot.config.app_id],
        'receivers_threshold' => 1,
        'state' => 'unspent'
      },
      {
        'transaction_hash' => 'cd' * 32,
        'output_index' => 1,
        'amount' => '0.5',
        'asset_id' => ASSET_ID,
        'receivers' => [MixinBot.config.app_id],
        'receivers_threshold' => 1,
        'state' => 'unspent'
      }
    ].freeze

    MULTISIG_UTXO = {
      'transaction_hash' => '12' * 32,
      'output_index' => 0,
      'amount' => '1.0',
      'asset_id' => ASSET_ID,
      'receivers' => [MixinBot.config.app_id, TEST_UID],
      'receivers_threshold' => 1,
      'state' => 'unspent'
    }.freeze

    def setup
      WebMock.reset!
      MixinApiStubs.register!
    end

    def teardown
      WebMock.reset!
      MixinApiStubs.register!
      super
    end

    def test_create_safe_multisig_request_posts_to_safe_multisigs_path
      MixinBot.api.create_safe_multisig_request(REQUEST_ID, RAW_HEX)
      assert_requested(:post, 'https://api.mixin.one/safe/multisigs', times: 1)
    end

    def test_create_safe_multisig_request_sends_array_body_with_request_id_and_raw
      MixinBot.api.create_safe_multisig_request(REQUEST_ID, RAW_HEX)
      assert_requested(
        :post,
        'https://api.mixin.one/safe/multisigs',
        body: [{ request_id: REQUEST_ID, raw: RAW_HEX }]
      )
    end

    def test_sign_safe_multisig_request_posts_to_sign_subpath
      MixinBot.api.sign_safe_multisig_request(REQUEST_ID, RAW_HEX)
      assert_requested(:post, "https://api.mixin.one/safe/multisigs/#{REQUEST_ID}/sign", times: 1)
    end

    def test_sign_safe_multisig_request_sends_raw_as_payload
      MixinBot.api.sign_safe_multisig_request(REQUEST_ID, RAW_HEX)
      assert_requested(
        :post,
        "https://api.mixin.one/safe/multisigs/#{REQUEST_ID}/sign",
        body: { raw: RAW_HEX }
      )
    end

    def test_unlock_safe_multisig_request_posts_to_unlock_subpath
      MixinBot.api.unlock_safe_multisig_request(REQUEST_ID)
      assert_requested(:post, "https://api.mixin.one/safe/multisigs/#{REQUEST_ID}/unlock", times: 1)
    end

    def test_safe_multisig_request_gets_request_by_id
      MixinBot.api.safe_multisig_request(REQUEST_ID)
      assert_requested(:get, "https://api.mixin.one/safe/multisigs/#{REQUEST_ID}", times: 1)
    end

    def test_fetch_safe_multisig_request_is_alias_for_safe_multisig_request
      MixinBot.api.fetch_safe_multisig_request(REQUEST_ID)
      assert_requested(:get, "https://api.mixin.one/safe/multisigs/#{REQUEST_ID}", times: 1)
    end

    def test_create_multisig_raw_tx_requires_array_receivers_and_senders
      error = assert_raises(MixinBot::ArgumentError) do
        MixinBot.api.create_multisig_raw_tx(
          asset_id: ASSET_ID, senders: [MixinBot.config.app_id], receivers: TEST_UID,
          threshold: 1, inputs: SAMPLE_INPUTS, amount: '0.5', trace_id: SecureRandom.uuid
        )
      end
      assert_equal 'receivers should be a non-empty array', error.message

      error = assert_raises(MixinBot::ArgumentError) do
        MixinBot.api.create_multisig_raw_tx(
          asset_id: ASSET_ID, senders: MixinBot.config.app_id, receivers: [TEST_UID],
          threshold: 1, inputs: SAMPLE_INPUTS, amount: '0.5', trace_id: SecureRandom.uuid
        )
      end
      assert_equal 'senders should be a non-empty array', error.message
    end

    def test_create_multisig_raw_tx_rejects_threshold_exceeding_receivers
      error = assert_raises(MixinBot::ArgumentError) do
        MixinBot.api.create_multisig_raw_tx(
          asset_id: ASSET_ID,
          senders: [MixinBot.config.app_id],
          receivers: [TEST_UID],
          threshold: 2,
          inputs: SAMPLE_INPUTS,
          amount: '0.5',
          trace_id: SecureRandom.uuid
        )
      end
      assert_equal 'threshold cannot exceed receivers', error.message
      assert_not_requested :post, 'https://api.mixin.one/safe/keys'
    end

    def test_create_multisig_raw_tx_calls_safe_keys_endpoint
      trace_id = SecureRandom.uuid
      MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '0.5',
        trace_id:
      )
      assert_requested(:post, 'https://api.mixin.one/safe/keys', times: 1)
    end

    def test_create_multisig_raw_tx_returns_a_hex_string
      trace_id = SecureRandom.uuid
      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '0.5',
        trace_id:
      )
      assert_kind_of String, raw
      assert_match(/\A[0-9a-f]+\z/, raw)
      # 0x7777 magic header — every Mixin transaction starts with the two-byte magic.
      assert raw.start_with?('7777'), "expected raw to start with 0x7777 magic, got: #{raw[0, 8]}"
    end

    def test_create_multisig_raw_tx_decodes_round_trip
      trace_id = SecureRandom.uuid
      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '0.5',
        trace_id:
      )
      decoded = MixinBot.utils.decode_raw_transaction(raw)
      assert_kind_of Hash, decoded
      assert decoded[:inputs].is_a?(Array)
      assert_equal SAMPLE_INPUTS.size, decoded[:inputs].size
      assert_equal(%w[0.5 0.5], decoded[:outputs].map { |output| output['amount'] })
    end

    def test_create_multisig_raw_tx_propagates_extra_field
      trace_id = SecureRandom.uuid
      extra_value = 'test of extra'
      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '0.5',
        trace_id:,
        extra: extra_value
      )
      decoded = MixinBot.utils.decode_raw_transaction(raw)
      # The encoder treats `extra` as raw bytes (no hex round-trip), so the
      # decoded `extra` field is the same string the caller passed in.
      assert_equal extra_value, decoded[:extra]
    end

    def test_create_multisig_raw_tx_default_extra_is_empty
      trace_id = SecureRandom.uuid
      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '0.5',
        trace_id:
      )
      decoded = MixinBot.utils.decode_raw_transaction(raw)
      assert_equal '', decoded[:extra]
    end

    def test_create_multisig_raw_tx_coerces_amount_string
      trace_id = SecureRandom.uuid
      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: 1,
        trace_id:
      )
      assert_kind_of String, raw
      assert_equal(['1'], MixinBot.utils.decode_raw_transaction(raw)[:outputs].map { |output| output['amount'] })
    end

    def test_safe_multisig_request_reports_signed_revoked_and_asserts_threshold
      pending = MixinBot::Models::SafeMultisigRequest.new(
        'request_id' => REQUEST_ID, 'senders_threshold' => 2, 'signers' => ['bot'], 'revoked_by' => ''
      )
      refute pending.signed?
      refute pending.revoked?

      signed = MixinBot::Models::SafeMultisigRequest.new(
        'request_id' => REQUEST_ID, 'senders_threshold' => 1, 'signers' => ['bot'], 'revoked_by' => ''
      )
      assert signed.signed?
      assert_same signed, signed.assert_signed!

      revoked = MixinBot::Models::SafeMultisigRequest.new(
        'request_id' => REQUEST_ID, 'senders_threshold' => 1, 'signers' => ['bot'], 'revoked_by' => 'admin'
      )
      assert revoked.revoked?
      refute revoked.signed?

      error = assert_raises(MixinBot::MultisigSigningIncompleteError) { pending.assert_signed! }
      assert_includes error.message, REQUEST_ID
    end

    def test_create_safe_multisig_transfer_builds_verifies_signs_and_submits
      request_id = SecureRandom.uuid
      create_bodies = []
      sign_bodies = []
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        list = JSON.parse(request.body)
        create_bodies << list
        item = list.first
        raw = item['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'type' => 'transaction_request',
                                'request_id' => item['request_id'],
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end
      stub_request(:post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign").to_return do |request|
        body = JSON.parse(request.body)
        sign_bodies << body
        raw = body['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => {
                                'type' => 'transaction_request',
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 1,
                                'revoked_by' => ''
                              }, 'error' => nil) }
      end

      result = MixinBot.api.create_safe_multisig_transfer(
        utxos: [MULTISIG_UTXO],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        memo: 'multisig payment',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )

      assert_instance_of MixinBot::Models::SafeMultisigRequest, result
      assert result.signed?
      assert_equal [MixinBot.config.app_id], result['signers']
      assert_equal request_id, create_bodies.dig(0, 0, 'request_id')
      assert_equal request_id, result['request_id']

      raw = create_bodies.dig(0, 0, 'raw')
      decoded = MixinBot.utils.decode_raw_transaction(raw)
      assert_equal 'multisig payment', decoded[:extra]
      assert_equal(%w[0.5 0.5], decoded[:outputs].map { |output| output['amount'] })
      assert_equal(%w[fffe01 fffe01], decoded[:outputs].map { |output| output['script'] })

      signed_raw = sign_bodies.first['raw']
      assert_equal Transaction.new(hex: raw).decode.hash, Transaction.new(hex: signed_raw).decode.hash
      assert_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign", times: 1
      assert_not_requested :post, 'https://api.mixin.one/safe/transaction/requests'
      assert_not_requested :post, 'https://api.mixin.one/safe/transactions'
    end

    def test_create_safe_multisig_transfer_returns_already_signed_matching_request_idempotently
      request_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        item = JSON.parse(request.body).first
        raw = item['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        signed_raw = signed_raw_for(raw)
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'type' => 'transaction_request',
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => signed_raw,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 1,
                                'revoked_by' => ''
                              }], 'error' => nil) }
      end

      result = MixinBot.api.create_safe_multisig_transfer(
        utxos: [MULTISIG_UTXO],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )

      assert_instance_of MixinBot::Models::SafeMultisigRequest, result
      assert result.signed?
      assert_equal [MixinBot.config.app_id], result['signers']
      assert_requested :post, 'https://api.mixin.one/safe/multisigs', times: 1
      assert_not_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign"
    end

    def test_create_safe_multisig_transfer_rejects_mismatched_payload_before_signing
      request_id = SecureRandom.uuid
      foreign_raw = build_unsigned_v5_raw(extra: 'tampered')
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |_request|
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => Transaction.new(hex: foreign_raw).decode.hash,
                                'raw_transaction' => foreign_raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      assert_raises(MixinBot::MultisigRequestMismatchError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [MULTISIG_UTXO],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_not_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign"
    end

    def test_create_safe_multisig_transfer_rejects_missing_request_id
      request_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        raw = JSON.parse(request.body).first['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'transaction_hash' => Transaction.new(hex: raw).decode.hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      error = assert_raises(MixinBot::MultisigRequestMismatchError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [MULTISIG_UTXO],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_includes error.message, 'request_id mismatch'
      assert_not_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign"
    end

    def test_create_safe_multisig_transfer_accepts_case_variant_request_id
      request_id = SecureRandom.uuid
      returned_id = request_id.upcase
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        raw = JSON.parse(request.body).first['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => returned_id,
                                'transaction_hash' => Transaction.new(hex: raw).decode.hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end
      stub_request(:post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign").to_return do |request|
        raw = JSON.parse(request.body)['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => {
                                'request_id' => returned_id,
                                'transaction_hash' => Transaction.new(hex: raw).decode.hash,
                                'raw_transaction' => raw,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 1,
                                'revoked_by' => ''
                              }, 'error' => nil) }
      end

      result = MixinBot.api.create_safe_multisig_transfer(
        utxos: [MULTISIG_UTXO],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )

      assert result.signed?
      assert_equal returned_id, result['request_id']
    end

    def test_create_safe_multisig_transfer_rejects_mismatched_request_id
      request_id = SecureRandom.uuid
      returned_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        raw = JSON.parse(request.body).first['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => returned_id,
                                'transaction_hash' => Transaction.new(hex: raw).decode.hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      error = assert_raises(MixinBot::MultisigRequestMismatchError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [MULTISIG_UTXO],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_includes error.message, 'request_id mismatch'
      assert_not_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign"
    end

    def test_create_safe_multisig_transfer_rejects_signed_response_with_mismatched_request_id
      request_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        raw = JSON.parse(request.body).first['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => Transaction.new(hex: raw).decode.hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end
      stub_request(:post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign").to_return do |request|
        raw = JSON.parse(request.body)['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => {
                                'request_id' => SecureRandom.uuid,
                                'transaction_hash' => Transaction.new(hex: raw).decode.hash,
                                'raw_transaction' => raw,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 1,
                                'revoked_by' => ''
                              }, 'error' => nil) }
      end

      error = assert_raises(MixinBot::MultisigRequestMismatchError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [MULTISIG_UTXO],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_includes error.message, 'request_id mismatch'
    end

    def test_create_safe_multisig_transfer_rejects_disagreeing_transaction_hash
      request_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        item = JSON.parse(request.body).first
        raw = item['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => '00' * 32,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      assert_raises(MixinBot::MultisigRequestMismatchError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [MULTISIG_UTXO],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_not_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign"
    end

    def test_create_safe_multisig_transfer_rejects_revoked_request_before_signing
      request_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        item = JSON.parse(request.body).first
        raw = item['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => 'admin-user-id',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      assert_raises(MixinBot::MultisigRequestRevokedError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [MULTISIG_UTXO],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_not_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign"
    end

    def test_create_safe_multisig_transfer_returns_partial_request_or_requires_threshold
      request_id = SecureRandom.uuid
      threshold_two_utxo = MULTISIG_UTXO.merge(
        'receivers' => [MixinBot.config.app_id, TEST_UID, TEST_UID_2],
        'receivers_threshold' => 2
      )
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        item = JSON.parse(request.body).first
        raw = item['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 2,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end
      stub_request(:post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign").to_return do |request|
        raw = JSON.parse(request.body)['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => {
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 2,
                                'revoked_by' => ''
                              }, 'error' => nil) }
      end

      partial = MixinBot.api.create_safe_multisig_transfer(
        utxos: [threshold_two_utxo],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )
      assert_instance_of MixinBot::Models::SafeMultisigRequest, partial
      refute partial.signed?
      assert_equal [MixinBot.config.app_id], partial['signers']

      assert_raises(MixinBot::MultisigSigningIncompleteError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [threshold_two_utxo],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY,
          require_signed: true
        )
      end
    end

    def test_create_safe_multisig_transfer_supports_multiple_uuid_and_xin_receivers_without_change
      request_id = SecureRandom.uuid
      keys_bodies = []
      stub_request(:post, 'https://api.mixin.one/safe/keys').to_return do |request|
        payload = JSON.parse(request.body)
        keys_bodies << payload
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => payload.map { { 'mask' => '33' * 32, 'keys' => ['44' * 32, '55' * 32] } },
                              'error' => nil) }
      end
      create_body = nil
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        create_body = JSON.parse(request.body)
        item = create_body.first
        raw = item['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 1,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end
      stub_request(:post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign").to_return do |request|
        raw = JSON.parse(request.body)['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => {
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 1,
                                'revoked_by' => ''
                              }, 'error' => nil) }
      end

      result = MixinBot.api.create_safe_multisig_transfer(
        utxos: [MULTISIG_UTXO.merge('amount' => '1')],
        receivers: [
          { members: [TEST_UID_2, TEST_UID], threshold: 2, amount: '0.4' },
          { members: [MixinBot::MainAddress::STORAGE_ADDRESS], threshold: 1, amount: '0.6' }
        ],
        memo: 'split receivers',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )

      assert result.signed?
      assert_equal 1, keys_bodies.size, 'exact-match consolidation must not request change ghost keys'
      assert_equal 1, keys_bodies.first.size
      assert_equal [TEST_UID, TEST_UID_2].sort, keys_bodies.first.first['receivers']

      decoded = MixinBot.utils.decode_raw_transaction(create_body.first['raw'])
      assert_equal 2, decoded[:outputs].size, 'no change output when inputs equal outputs'
      assert_equal(%w[0.4 0.6], decoded[:outputs].map { |output| output['amount'] })
      assert_equal(%w[fffe02 fffe01], decoded[:outputs].map { |output| output['script'] })
      assert_equal 2, decoded[:outputs].first['keys'].size
      assert_equal 1, decoded[:outputs].last['keys'].size
    end

    def test_create_safe_transfer_auto_dispatches_multisig_inputs
      request_id = SecureRandom.uuid
      result = MixinBot.api.create_safe_transfer(
        utxos: [MULTISIG_UTXO],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )

      assert_instance_of MixinBot::Models::SafeMultisigRequest, result
      assert result.signed?
      assert_requested :post, 'https://api.mixin.one/safe/multisigs', times: 1
      assert_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign", times: 1
      assert_not_requested :post, 'https://api.mixin.one/safe/transaction/requests'
      assert_not_requested :post, 'https://api.mixin.one/safe/transactions'
    end

    def test_create_safe_transfer_rejects_mismatched_single_sig_request
      request_id = SecureRandom.uuid
      foreign_raw = build_unsigned_v5_raw(extra: 'tampered')
      stub_request(:post, 'https://api.mixin.one/safe/transaction/requests').to_return do |_request|
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => Transaction.new(hex: foreign_raw).decode.hash,
                                'raw_transaction' => foreign_raw,
                                'state' => 'pending',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      assert_raises(MixinBot::MultisigRequestMismatchError) do
        MixinBot.api.create_safe_transfer(
          utxos: [SAMPLE_INPUTS.first],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_not_requested :post, 'https://api.mixin.one/safe/transactions'
    end

    def test_create_safe_transfer_rejects_mismatched_request_id
      request_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/transaction/requests').to_return do |request|
        raw = JSON.parse(request.body).first['raw']
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => SecureRandom.uuid,
                                'transaction_hash' => Transaction.new(hex: raw).decode.hash,
                                'raw_transaction' => raw,
                                'state' => 'pending',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      error = assert_raises(MixinBot::MultisigRequestMismatchError) do
        MixinBot.api.create_safe_transfer(
          utxos: [SAMPLE_INPUTS.first],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY
        )
      end
      assert_includes error.message, 'request_id mismatch'
      assert_not_requested :post, 'https://api.mixin.one/safe/transactions'
    end

    def test_sign_safe_transaction_rejects_revoked_and_mismatched_requests
      raw = build_unsigned_v5_raw(extra: 'local')
      utxos = [{ 'transaction_hash' => 'cd' * 32, 'output_index' => 0, 'keys' => ['11' * 32] }]

      assert_raises(MixinBot::MultisigRequestRevokedError) do
        SIGN_SAFE_TRANSACTION.bind_call(
          MixinBot.api,
          raw:,
          utxos:,
          request: { 'views' => ['55' * 32], 'revoked_by' => 'admin' },
          spend_key: SPEND_KEY
        )
      end

      other_raw = build_unsigned_v5_raw(extra: 'other')
      assert_raises(MixinBot::MultisigRequestMismatchError) do
        SIGN_SAFE_TRANSACTION.bind_call(
          MixinBot.api,
          raw:,
          utxos:,
          request: {
            'views' => ['55' * 32],
            'raw_transaction' => other_raw,
            'transaction_hash' => Transaction.new(hex: other_raw).decode.hash
          },
          spend_key: SPEND_KEY
        )
      end
    end

    def test_create_multisig_raw_tx_uses_threshold_for_primary_output_and_sorts_members
      trace_id = SecureRandom.uuid
      keys_bodies = []
      stub_request(:post, 'https://api.mixin.one/safe/keys').to_return do |request|
        payload = JSON.parse(request.body)
        keys_bodies << payload
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => payload.map { { 'mask' => '33' * 32, 'keys' => ['44' * 32, '55' * 32] } },
                              'error' => nil) }
      end

      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [TEST_UID_2, MixinBot.config.app_id],
        receivers: [TEST_UID_2, TEST_UID],
        threshold: 2,
        inputs: SAMPLE_INPUTS,
        amount: '0.5',
        trace_id:
      )

      decoded = MixinBot.utils.decode_raw_transaction(raw)
      assert_equal(%w[fffe02 fffe01], decoded[:outputs].map { |output| output['script'] })
      assert_equal [TEST_UID, TEST_UID_2].sort, keys_bodies.last.first['receivers']
      assert_equal [MixinBot.config.app_id, TEST_UID_2].sort, keys_bodies.last.last['receivers']
    end

    def test_create_multisig_raw_tx_supports_xin_receivers_and_exact_match_without_change
      trace_id = SecureRandom.uuid
      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [MixinBot::MainAddress::STORAGE_ADDRESS],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '1',
        trace_id:
      )

      decoded = MixinBot.utils.decode_raw_transaction(raw)
      assert_equal 1, decoded[:outputs].size
      assert_equal(['1'], decoded[:outputs].map { |output| output['amount'] })
      assert_not_requested :post, 'https://api.mixin.one/safe/keys'
    end

    def test_create_multisig_raw_tx_requests_only_output_ghost_keys_for_exact_match
      trace_id = SecureRandom.uuid
      keys_bodies = []
      stub_request(:post, 'https://api.mixin.one/safe/keys').to_return do |request|
        payload = JSON.parse(request.body)
        keys_bodies << payload
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => payload.map { { 'mask' => '33' * 32, 'keys' => ['44' * 32] } },
                              'error' => nil) }
      end

      raw = MixinBot.api.create_multisig_raw_tx(
        asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '1',
        trace_id:
      )

      assert_equal 1, keys_bodies.size
      assert_equal 1, keys_bodies.first.size
      assert_equal 1, MixinBot.utils.decode_raw_transaction(raw)[:outputs].size
    end

    def test_create_multisig_raw_tx_accepts_legacy_underscore_asset_id
      raw = MixinBot.api.create_multisig_raw_tx(
        _asset_id: ASSET_ID,
        senders: [MixinBot.config.app_id],
        receivers: [TEST_UID],
        threshold: 1,
        inputs: SAMPLE_INPUTS,
        amount: '1',
        trace_id: SecureRandom.uuid
      )

      assert raw.start_with?('7777')
    end

    def test_create_safe_multisig_transfer_accepts_minimal_partial_sign_response
      request_id = SecureRandom.uuid
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        item = JSON.parse(request.body).first
        raw = item['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [],
                                'senders_threshold' => 2,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end
      stub_request(:post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign").to_return do |_request|
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => {
                                'request_id' => request_id,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 2,
                                'revoked_by' => ''
                              }, 'error' => nil) }
      end
      threshold_two_utxo = MULTISIG_UTXO.merge(
        'receivers' => [MixinBot.config.app_id, TEST_UID, TEST_UID_2],
        'receivers_threshold' => 2
      )

      partial = MixinBot.api.create_safe_multisig_transfer(
        utxos: [threshold_two_utxo],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )
      assert_instance_of MixinBot::Models::SafeMultisigRequest, partial
      refute partial.signed?
      assert_equal [MixinBot.config.app_id], partial['signers']

      assert_raises(MixinBot::MultisigSigningIncompleteError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [threshold_two_utxo],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY,
          require_signed: true
        )
      end
    end

    def test_create_safe_multisig_transfer_does_not_resign_partial_request_already_signed_by_member
      request_id = SecureRandom.uuid
      threshold_two_utxo = MULTISIG_UTXO.merge(
        'receivers' => [MixinBot.config.app_id, TEST_UID, TEST_UID_2],
        'receivers_threshold' => 2
      )
      stub_request(:post, 'https://api.mixin.one/safe/multisigs').to_return do |request|
        raw = JSON.parse(request.body).first['raw']
        hash = MixinBot::Transaction.new(hex: raw).decode.hash
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [{
                                'request_id' => request_id,
                                'transaction_hash' => hash,
                                'raw_transaction' => raw,
                                'signers' => [MixinBot.config.app_id],
                                'senders_threshold' => 2,
                                'revoked_by' => '',
                                'views' => ['55' * 32]
                              }], 'error' => nil) }
      end

      partial = MixinBot.api.create_safe_multisig_transfer(
        utxos: [threshold_two_utxo],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: request_id,
        spend_key: SPEND_KEY
      )

      assert_instance_of MixinBot::Models::SafeMultisigRequest, partial
      refute partial.signed?
      assert_equal [MixinBot.config.app_id], partial['signers']
      assert_requested :post, 'https://api.mixin.one/safe/multisigs', times: 1

      assert_raises(MixinBot::MultisigSigningIncompleteError) do
        MixinBot.api.create_safe_multisig_transfer(
          utxos: [threshold_two_utxo],
          members: TEST_UID,
          threshold: 1,
          amount: '0.5',
          trace_id: request_id,
          spend_key: SPEND_KEY,
          require_signed: true
        )
      end
      assert_requested :post, 'https://api.mixin.one/safe/multisigs', times: 2
      assert_not_requested :post, "https://api.mixin.one/safe/multisigs/#{request_id}/sign"
    end

    def test_create_safe_multisig_transfer_signs_through_this_api_instance
      api = dedicated_api
      calls = []
      api.define_singleton_method(:sign_safe_transaction) do |**kwargs|
        calls << kwargs
        tx = MixinBot.utils.decode_raw_transaction(kwargs[:raw])
        tx[:signatures] = Array.new(tx[:inputs].size) { { 0 => '11' * 64 } }
        MixinBot.utils.encode_raw_transaction(tx)
      end

      result = api.create_safe_multisig_transfer(
        utxos: [MULTISIG_UTXO],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: SecureRandom.uuid,
        spend_key: SPEND_KEY
      )

      assert result.signed?
      assert_equal 1, calls.size
      assert_equal SPEND_KEY, calls.first[:spend_key]
    end

    def test_create_safe_transfer_signs_through_this_api_instance
      api = dedicated_api
      calls = []
      api.define_singleton_method(:sign_safe_transaction) do |**kwargs|
        calls << kwargs
        tx = MixinBot.utils.decode_raw_transaction(kwargs[:raw])
        tx[:signatures] = Array.new(tx[:inputs].size) { { 0 => '11' * 64 } }
        MixinBot.utils.encode_raw_transaction(tx)
      end

      result = api.create_safe_transfer(
        utxos: [SAMPLE_INPUTS.first],
        members: TEST_UID,
        threshold: 1,
        amount: '0.5',
        trace_id: SecureRandom.uuid,
        spend_key: SPEND_KEY
      )

      assert_equal 1, calls.size
      assert_equal MixinBot.utils.decode_key(SPEND_KEY), calls.first[:spend_key]
      assert result.dig('data', 0, 'request_id')
    end

    private

    def dedicated_api
      MixinBot::API.new(
        app_id: MixinBot.config.app_id,
        session_id: MixinBot.config.session_id,
        session_private_key: MixinBot.config.session_private_key,
        server_public_key: MixinBot.config.server_public_key,
        spend_key: SPEND_KEY
      )
    end

    def build_unsigned_v5_raw(extra:)
      Transaction.new(
        version: 5,
        asset: 'ab' * 32,
        inputs: [{ 'hash' => 'cd' * 32, 'index' => 0 }],
        outputs: [{
          'type' => 0,
          'amount' => '0.5',
          'keys' => ['11' * 32],
          'mask' => '22' * 32,
          'script' => 'fffe01'
        }],
        extra:,
        references: []
      ).encode.hex
    end

    def signed_raw_for(raw)
      tx = MixinBot.utils.decode_raw_transaction(raw)
      tx[:signatures] = Array.new(tx[:inputs].size) { { 0 => '11' * 64 } }
      MixinBot.utils.encode_raw_transaction(tx)
    end
  end
end

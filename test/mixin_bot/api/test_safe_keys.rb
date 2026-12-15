# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestSafeKeys < Minitest::Test
    include WebMock::API

    TRACE_ID = '11111111-1111-4111-8111-111111111111'

    def setup
      super
      @bodies = []
      stub_request(:post, 'https://api.mixin.one/safe/keys').to_return do |request|
        payload = JSON.parse(request.body)
        @bodies << payload
        data = payload.map { { 'mask' => '33' * 32, 'keys' => ['44' * 32] } }
        { status: 200, headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate({ 'data' => data, 'error' => nil }) }
      end
    end

    def test_generate_safe_keys_sorts_and_canonicalizes_uuid_receivers
      members = %w[CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa]

      MixinBot.api.generate_safe_keys(
        [{ members:, threshold: 2, mix_address: 'MIX-test' }],
        trace_id: TRACE_ID
      )

      payload = @bodies.last
      receivers = payload.map { |item| item['receivers'] }
      assert_equal [%w[aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa cccccccc-cccc-4ccc-8ccc-cccccccccccc]], receivers
      assert_equal 0, payload.first['index']
      assert_equal 'af5178ed-fa61-38da-8659-e2f11e0a92e7', payload.first['hint']
    end

    def test_request_ghost_recipients_with_trace_id_derives_hint_from_trace_and_output_index
      recipients = [
        { members: ['BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB'], threshold: 1, mix_address: 'MIX-a' },
        { members: ['bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'], threshold: 1, mix_address: 'MIX-b' }
      ]

      MixinBot.api.request_ghost_recipients_with_trace_id(recipients, TRACE_ID)

      payload = @bodies.last
      receivers = payload.map { |item| item['receivers'] }
      indexes = payload.map { |item| item['index'] }
      hints = payload.map { |item| item['hint'] }
      assert_equal [%w[bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb]], receivers.uniq
      assert_equal [0, 1], indexes
      assert_equal %w[af5178ed-fa61-38da-8659-e2f11e0a92e7 3f205f4f-7586-3737-898b-bc8e32cf7cc0], hints
    end

    def test_create_safe_transfer_derives_hints_from_request_id
      MixinBot.api.create_safe_transfer(
        asset_id: CNB_ASSET_ID,
        members: TEST_UID,
        amount: 0.001,
        request_id: TRACE_ID,
        spend_key: SPEND_KEY
      )

      payload = @bodies.last
      indexes = payload.map { |item| item['index'] }
      hints = payload.map { |item| item['hint'] }
      assert_equal [0, 1], indexes
      assert_equal %w[af5178ed-fa61-38da-8659-e2f11e0a92e7 3f205f4f-7586-3737-898b-bc8e32cf7cc0], hints
    end

    def test_create_safe_keys_rejects_invalid_field_types_before_request
      api = MixinBot.api

      error = assert_raises(MixinBot::ArgumentError) { api.create_safe_keys({ receivers: TEST_UID, index: 0 }) }
      assert_equal 'invalid receivers', error.message

      error = assert_raises(MixinBot::ArgumentError) { api.create_safe_keys({ receivers: [TEST_UID], index: '0' }) }
      assert_equal 'invalid index', error.message

      error = assert_raises(MixinBot::ArgumentError) do
        api.create_safe_keys({ receivers: [TEST_UID], index: 0, hint: '' })
      end
      assert_equal 'invalid hint', error.message

      assert_empty @bodies
    end
  end
end

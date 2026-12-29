# frozen_string_literal: true

require 'test_helper'
require 'base64'

module MixinBot
  class TestSupport < Minitest::Test
    def test_blank_present_and_presence
      [nil, false, '', '   ', "\t\n", :'', :'   ', [], {}].each do |value|
        assert Support.blank?(value), "expected #{value.inspect} to be blank"
        refute Support.present?(value), "expected #{value.inspect} not to be present"
        assert_nil Support.presence(value)
      end

      [true, 0, 'x', ' a ', :ok, [1], { a: 1 }].each do |value|
        refute Support.blank?(value), "expected #{value.inspect} not to be blank"
        assert Support.present?(value), "expected #{value.inspect} to be present"
        assert_equal value, Support.presence(value)
      end
    end

    def test_base64_matches_stdlib_and_rejects_invalid_input
      raw = "hello\x00\xFFworld?".b
      assert_equal Base64.encode64(raw), Support::Base64.encode64(raw)
      assert_equal raw, Support::Base64.decode64(Support::Base64.encode64(raw))
      assert_equal Base64.strict_encode64(raw), Support::Base64.strict_encode64(raw)
      assert_equal raw, Support::Base64.strict_decode64(Support::Base64.strict_encode64(raw))
      assert_equal Base64.urlsafe_encode64(raw, padding: false), Support::Base64.urlsafe_encode64(raw, padding: false)
      assert_equal Base64.urlsafe_encode64(raw, padding: true), Support::Base64.urlsafe_encode64(raw, padding: true)
      assert_equal raw, Support::Base64.urlsafe_decode64(Support::Base64.urlsafe_encode64(raw, padding: false))
      assert_equal raw, Support::Base64.urlsafe_decode64(Support::Base64.urlsafe_encode64(raw, padding: true))
      assert_equal '', Support::Base64.urlsafe_decode64('')
      assert_raises(::ArgumentError) { Support::Base64.urlsafe_decode64('***') }
      assert_raises(::ArgumentError) { Support::Base64.urlsafe_decode64('a') }
      assert_raises(::ArgumentError) { Support::Base64.urlsafe_decode64('ab+c') }
      assert_raises(::ArgumentError) { Support::Base64.urlsafe_decode64("ab\nc") }
    end

    def test_compact_blank_and_key_helpers
      hash = { a: 1, b: '', c: nil, d: '   ', e: false, f: [], g: 'ok' }
      assert_equal({ a: 1, g: 'ok' }, Support.compact_blank(hash))
      assert_equal({ 'a' => 1, 'b' => 2 }, Support.stringify_keys(a: 1, 'b' => 2))
      assert_equal({ a: 1, b: 2 }, Support.symbolize_keys('a' => 1, b: 2))
      assert_equal(
        { 'a' => [{ 'b' => 1 }], 'c' => 2 },
        Support.deep_stringify_keys(a: [{ b: 1 }], c: 2)
      )
      assert_nil Support.indifferent_hash(nil)
    end

    def test_indifferent_hash_operations_and_equality
      ih = Support::IndifferentHash.from(a: 1, nested: { b: 2 }, list: [{ c: 3 }])
      assert_equal 1, ih[:a]
      assert_equal 1, ih['a']
      assert_equal 2, ih.dig(:nested, 'b')
      assert_equal 3, ih.dig('list', 0, :c)
      assert ih.key?(:a)
      assert ih.include?('a')
      assert_equal 1, ih.fetch(:a)
      assert_equal [1, 2], [ih.values_at(:a).first, ih[:nested][:b]]
      assert_equal({ 'a' => 1 }, ih.slice(:a))
      assert_equal({ 'nested' => { 'b' => 2 }, 'list' => [{ 'c' => 3 }] }, ih.except(:a))
      assert_equal({ 'a' => 1, 'd' => 4 }, ih.slice('a').merge(d: 4))
      assert_same ih, ih.with_indifferent_access
      assert_equal Hash, ih.to_h.class
      assert_equal 1, ih.delete(:a)
      refute ih.key?('a')
    end

    def test_deprecator_behaviors
      deprecator = MixinBot::Deprecator.new('2.0', 'MixinBot', behavior: :silence)
      assert_nil deprecator.warn('ignored')

      messages = []
      deprecator.behavior = ->(msg, _callstack) { messages << msg }
      deprecator.warn('custom')
      assert_equal ['DEPRECATION WARNING: custom'], messages

      deprecator.behavior = :raise
      assert_raises(RuntimeError) { deprecator.warn('boom') }
    end
  end
end

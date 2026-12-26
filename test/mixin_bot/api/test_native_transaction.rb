# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestNativeTransaction < Minitest::Test
    FakeStatus = Struct.new(:success?, :exitstatus)

    def setup
      OfflineConfig.apply!
      @api = MixinBot::API.new
    end

    def test_encode_raw_transaction_native_uses_argv_without_shell
      calls = []
      json = %({"extra":"hello'; touch /tmp/pwned #"})
      capture3_stub = lambda do |*args|
        calls << args
        if args == %w[which mixin]
          ["/usr/bin/mixin\n", '', FakeStatus.new(true, 0)]
        else
          ["deadbeef\n", '', FakeStatus.new(true, 0)]
        end
      end

      result = with_singleton_methods(Open3, capture3: capture3_stub) do
        @api.encode_raw_transaction_native(json)
      end

      assert_equal 'deadbeef', result
      assert_equal [%w[which mixin], ['mixin', 'signrawtransaction', '--raw', json]], calls
    end

    def test_encode_raw_transaction_native_rejects_invalid_json_before_exec
      calls = []
      capture3_stub = lambda do |*args|
        calls << args
        ["/usr/bin/mixin\n", '', FakeStatus.new(true, 0)]
      end

      with_singleton_methods(Open3, capture3: capture3_stub) do
        assert_raises(MixinBot::ArgumentError) { @api.encode_raw_transaction_native(123) }
        assert_raises(MixinBot::ArgumentError) { @api.encode_raw_transaction_native("not json '; id #") }
      end

      assert_equal [%w[which mixin], %w[which mixin]], calls
    end

    def test_encode_raw_transaction_native_raises_on_nonzero_exit_status
      capture3_stub = lambda do |*args|
        if args == %w[which mixin]
          ["/usr/bin/mixin\n", '', FakeStatus.new(true, 0)]
        else
          ['', '', FakeStatus.new(false, 2)]
        end
      end

      with_singleton_methods(Open3, capture3: capture3_stub) do
        error = assert_raises(RuntimeError) { @api.encode_raw_transaction_native('{}') }
        assert_match(/status 2/, error.message)
      end
    end

    def test_decode_raw_transaction_native_uses_argv_without_shell
      calls = []
      raw = 'deadbeef'
      capture3_stub = lambda do |*args|
        calls << args
        if args == %w[which mixin]
          ["/usr/bin/mixin\n", '', FakeStatus.new(true, 0)]
        else
          ["{\"version\":5}\n", '', FakeStatus.new(true, 0)]
        end
      end

      result = with_singleton_methods(Open3, capture3: capture3_stub) do
        @api.decode_raw_transaction_native(raw)
      end

      assert_equal({ 'version' => 5 }, result)
      assert_equal [%w[which mixin], ['mixin', 'decoderawtransaction', '--raw', raw]], calls
    end

    def test_decode_raw_transaction_native_rejects_invalid_hex_before_exec
      calls = []
      capture3_stub = lambda do |*args|
        calls << args
        ["/usr/bin/mixin\n", '', FakeStatus.new(true, 0)]
      end

      with_singleton_methods(Open3, capture3: capture3_stub) do
        ['', 'abc', 'zz00', "' ; id #", 123].each do |bad|
          assert_raises(MixinBot::ArgumentError) { @api.decode_raw_transaction_native(bad) }
        end
      end

      assert_equal Array.new(5, %w[which mixin]), calls
    end

    def test_decode_raw_transaction_native_raises_on_nonzero_exit_status
      capture3_stub = lambda do |*args|
        if args == %w[which mixin]
          ["/usr/bin/mixin\n", '', FakeStatus.new(true, 0)]
        else
          ['', '', FakeStatus.new(false, 3)]
        end
      end

      with_singleton_methods(Open3, capture3: capture3_stub) do
        error = assert_raises(RuntimeError) { @api.decode_raw_transaction_native('00aa') }
        assert_match(/status 3/, error.message)
      end
    end

    def test_command_predicate_uses_argv_and_handles_missing_which
      calls = []
      capture3_stub = lambda do |*args|
        calls << args
        ['', '', FakeStatus.new(false, 1)]
      end

      with_singleton_methods(Open3, capture3: capture3_stub) do
        assert_equal false, @api.send(:command?, 'mixin; id')
      end
      assert_equal [['which', 'mixin; id']], calls

      with_singleton_methods(Open3, capture3: ->(*) { raise Errno::ENOENT, 'which' }) do
        assert_equal false, @api.send(:command?, 'mixin')
      end
    end
  end
end

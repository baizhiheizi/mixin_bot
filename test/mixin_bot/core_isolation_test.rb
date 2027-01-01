# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'

module MixinBot
  class CoreIsolationTest < Minitest::Test
    def test_core_loads_without_dropped_or_optional_dependencies
      lib_dir = File.expand_path('../../lib', __dir__)
      script = <<~RUBY
        BLOCKED_PREFIXES = %w[
          faraday jose eth async protocol/websocket thor
          active_support sha3 awesome_print cli/ui base64 logger digest/blake3
        ].freeze

        module Kernel
          alias __orig_require_for_isolation require
          define_method(:require) do |name|
            if BLOCKED_PREFIXES.any? { |prefix| name == prefix || name.start_with?("\#{prefix}/") }
              raise LoadError, "blocked optional dependency: \#{name}"
            end
            __orig_require_for_isolation(name)
          end
        end

        $LOAD_PATH.unshift(#{lib_dir.inspect})
        require 'mixin_bot'

        forbidden = {
          'ActiveSupport' => defined?(::ActiveSupport),
          'MixinBot::CLI' => defined?(::MixinBot::CLI),
          'Thor' => defined?(::Thor),
          'SHA3' => defined?(::SHA3),
          'AwesomePrint' => defined?(::AwesomePrint),
          'CLI::UI' => defined?(::CLI) && defined?(::CLI::UI),
          'Faraday' => defined?(::Faraday),
          'JOSE' => defined?(::JOSE),
          'Eth' => defined?(::Eth),
          'Async' => defined?(::Async),
          'MVM' => defined?(::MVM),
          'Logger' => defined?(::Logger),
          'Base64' => defined?(::Base64),
          'Digest::Blake3' => defined?(::Digest::Blake3)
        }.select { |_k, v| v }

        abort("unexpected constants defined: \#{forbidden.keys.join(', ')}") unless forbidden.empty?
        abort('sha3_256_hex missing') unless MixinBot.utils.sha3_256_hex('abc').size == 64
        abort('blake3_hex mismatch') unless MixinBot.utils.blake3_hex('') == 'af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262'
        abort('Support::Base64 mismatch') unless MixinBot::Support::Base64.urlsafe_decode64('aGk') == 'hi'
      RUBY

      stdout, stderr, status = Open3.capture3(RbConfig.ruby, '--disable-gems', '-e', script)
      if !status.success? && stderr.include?('LoadError') && !stderr.include?('blocked optional dependency')
        stdout, stderr, status = Open3.capture3(RbConfig.ruby, '-e', "require 'bundler/setup'\n#{script}")
      end

      assert status.success?, "isolation subprocess failed:\nstdout: #{stdout}\nstderr: #{stderr}"
    end
  end
end

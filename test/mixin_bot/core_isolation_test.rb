# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'

module MixinBot
  class CoreIsolationTest < Minitest::Test
    def test_core_loads_without_dropped_runtime_dependencies_or_cli
      lib_dir = File.expand_path('../../lib', __dir__)
      script = <<~RUBY
        blocked = %w[active_support sha3 awesome_print cli/ui faraday/multipart thor]
        module Kernel
          alias __orig_require_for_isolation require
          def require(name)
            blocked = %w[active_support sha3 awesome_print cli/ui faraday/multipart thor]
            if blocked.any? { |prefix| name == prefix || name.start_with?(prefix + '/') }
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
          'CLI::UI' => defined?(::CLI) && defined?(::CLI::UI)
        }.select { |_k, v| v }

        abort("unexpected constants defined: \#{forbidden.keys.join(', ')}") unless forbidden.empty?
        abort('sha3_256_hex missing') unless MixinBot.utils.sha3_256_hex('abc').size == 64
      RUBY

      stdout, stderr, status = Open3.capture3(RbConfig.ruby, '--disable-gems', '-e', script)
      # If third-party kept gems (faraday, jose, etc.) are only under bundler, retry with bundler/setup.
      if !status.success? && stderr.include?('LoadError') && !stderr.include?('blocked optional dependency')
        stdout, stderr, status = Open3.capture3(RbConfig.ruby, '-e', "require 'bundler/setup'\n#{script}")
      end

      assert status.success?, "isolation subprocess failed:\nstdout: #{stdout}\nstderr: #{stderr}"
    end
  end
end

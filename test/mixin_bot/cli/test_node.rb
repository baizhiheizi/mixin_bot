# frozen_string_literal: true

require 'test_helper'
require 'mixin_bot/cli'
require 'open3'
require 'rbconfig'
require 'tmpdir'

module MixinBot
  class TestNodeCLI < Minitest::Test
    def test_parse_mixin_cli_output_parses_json
      cli = NodeCLI.new
      assert_equal({ batch: 1, transaction: 'txhash' }, cli.send(:parse_mixin_cli_output, '{"batch":1,"transaction":"txhash"}'))
    end

    def test_parse_mixin_cli_output_rejects_non_json_without_eval
      cli = NodeCLI.new
      Dir.mktmpdir do |dir|
        marker = File.join(dir, 'evaluated')
        error = assert_raises(MixinBot::ArgumentError) do
          cli.send(:parse_mixin_cli_output, "{evil: File.write(#{marker.inspect}, 'boom')}")
        end

        assert_match(/invalid mixin CLI JSON output/i, error.message)
        refute File.exist?(marker)
      end
    end

    def test_listallnodes_uses_node_option_and_env_default
      calls = []
      fake_capture = lambda do |*args|
        calls << args
        ['[]', '', Struct.new(:success?).new(true)]
      end

      with_singleton_methods(CLIHelpers, command?: ->(_) { true }) do
        with_singleton_methods(Open3, capture3: fake_capture) do
          with_env('MIXIN_NODE_RPC', nil) do
            capture_io { NodeCLI.start(['listallnodes']) }
          end

          with_env('MIXIN_NODE_RPC', '127.0.0.1:8239') do
            capture_io { NodeCLI.start(['listallnodes']) }
            capture_io { NodeCLI.start(['listallnodes', '--node', '10.0.0.1:9000']) }
          end
        end
      end

      assert_equal [
        ['mixin', '-n', NodeCLI::DEFAULT_NODE_RPC, 'listallnodes'],
        ['mixin', '-n', '127.0.0.1:8239', 'listallnodes'],
        ['mixin', '-n', '10.0.0.1:9000', 'listallnodes']
      ], calls
    end

    def test_command_checks_path_executables
      Dir.mktmpdir do |dir|
        exec_file = File.join(dir, 'mixin_exec')
        File.write(exec_file, "#!/bin/sh\nexit 0\n")
        File.chmod(0o755, exec_file)

        plain_file = File.join(dir, 'mixin_plain')
        File.write(plain_file, "not executable\n")
        File.chmod(0o644, plain_file)

        exec_dir = File.join(dir, 'mixin_dir')
        Dir.mkdir(exec_dir)
        File.chmod(0o755, exec_dir)

        with_env('PATH', dir) do
          assert CLIHelpers.command?('mixin_exec')
          refute CLIHelpers.command?('mixin_plain')
          refute CLIHelpers.command?('mixin_dir')
          refute CLIHelpers.command?('mixin_missing')
        end
      end
    end

    def test_requiring_cli_does_not_load_cli_ui_awesome_print_or_thor
      stdout, stderr, status = Open3.capture3(
        RbConfig.ruby,
        '-Ilib',
        '-e',
        <<~RUBY
          require 'mixin_bot/cli'
          print [defined?(CLI::UI), defined?(AwesomePrint), defined?(Thor)].map(&:to_s).join(',')
        RUBY
      )

      assert status.success?, "subprocess failed: #{stderr}"
      assert_equal ',,', stdout
    end

    def test_dead_invoke_utils_removed_from_cli
      refute CLI.private_method_defined?(:invoke_utils)
      refute CLI.method_defined?(:invoke_utils)
    end

    private

    def with_env(key, value)
      previous = ENV.fetch(key, nil)
      value.nil? ? ENV.delete(key) : ENV[key] = value
      yield
    ensure
      previous.nil? ? ENV.delete(key) : ENV[key] = previous
    end
  end
end

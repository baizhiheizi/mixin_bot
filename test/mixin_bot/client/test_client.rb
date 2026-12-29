# frozen_string_literal: true

require 'test_helper'
require 'mvm'

module MixinBot
  class TestClient < Minitest::Test
    def test_default_configuration_applies_no_http_timeout
      client = Client.new(Configuration.new)

      assert_nil client.conn.timeout
    end

    def test_configured_http_timeout_reaches_the_transport
      config = Configuration.new(http_timeout: 5)
      client = Client.new(config)

      assert_equal 5, client.conn.timeout
      http = client.conn.build_http
      assert_equal 5, http.open_timeout
      assert_equal 5, http.read_timeout
      assert_equal 5, http.write_timeout
    end

    def test_http_timeout_must_be_a_positive_number
      assert_raises(ArgumentError) { Configuration.new(http_timeout: 0) }
      assert_raises(ArgumentError) { Configuration.new(http_timeout: -3) }
      assert_raises(ArgumentError) { Configuration.new(http_timeout: 'five') }
    end

    def test_global_configuration_timeout_is_applied
      previous = MixinBot.config.http_timeout
      MixinBot.config.http_timeout = 7

      client = Client.new(nil)

      assert_equal 7, client.conn.timeout
    ensure
      MixinBot.config.http_timeout = previous
    end

    def test_default_configuration_applies_no_manual_proxy
      with_cleared_proxy_env do
        client = Client.new(Configuration.new)

        assert_nil client.conn.proxy
      end
    end

    def test_configured_proxy_reaches_transport_and_net_http
      config = Configuration.new(proxy: 'https://alice:s3cr3t@127.0.0.1:7890')
      client = Client.new(config)

      assert_equal '127.0.0.1', client.conn.proxy.host
      assert_equal 7890, client.conn.proxy.port
      assert_equal 'alice', client.conn.proxy.user
      assert_equal 's3cr3t', client.conn.proxy.password

      http = client.conn.build_http(URI('https://api.mixin.one/me'))

      assert_equal '127.0.0.1', http.proxy_address
      assert_equal 7890, http.proxy_port
      assert_equal 'alice', http.proxy_user
      assert_equal 's3cr3t', http.proxy_pass
      assert http.instance_variable_get(:@proxy_use_ssl)
    end

    def test_global_configuration_proxy_changes_rebuild_connection_dynamically
      previous = MixinBot.config.proxy
      with_cleared_proxy_env do
        MixinBot.config.proxy = nil
        client = Client.new(nil)
        assert_nil client.conn.proxy

        MixinBot.config.proxy = 'http://127.0.0.1:7890'
        assert_equal '127.0.0.1', client.conn.proxy.host
        assert_equal 7890, client.conn.proxy.port

        MixinBot.config.proxy = nil
        assert_nil client.conn.proxy
      end
    ensure
      MixinBot.config.proxy = previous
    end

    def test_isolated_api_proxy_does_not_mutate_global_config
      previous = MixinBot.config.proxy
      MixinBot.config.proxy = nil

      api = MixinBot::API.new(proxy: 'http://127.0.0.1:8888')

      assert_equal 8888, api.client.conn.proxy.port
      assert_nil MixinBot.config.proxy
    ensure
      MixinBot.config.proxy = previous
    end

    def test_mvm_client_routes_through_global_and_instance_proxy
      previous = MixinBot.config.proxy
      with_cleared_proxy_env do
        MixinBot.config.proxy = nil
        global_client = MVM::Client.new('bridge.mvm.dev')
        assert_nil global_client.conn.proxy

        MixinBot.config.proxy = 'http://127.0.0.1:7890'
        assert_equal 7890, global_client.conn.proxy.port

        override_client = MVM::Client.new('bridge.mvm.dev', proxy: 'http://127.0.0.1:9999')
        assert_equal 9999, override_client.conn.proxy.port

        MixinBot.config.proxy = nil
        assert_nil global_client.conn.proxy
        assert_equal 9999, override_client.conn.proxy.port
      end
    ensure
      MixinBot.config.proxy = previous
    end

    def test_transport_redacts_auth_headers_in_debug_logs
      lines = []
      transport = HTTP::Transport.new(url: 'https://api.mixin.one', debug: true, logger: ->(msg) { lines << msg })
      WebMock.stub_request(:get, 'https://api.mixin.one/me').to_return(status: 200, body: '{}', headers: { 'Content-Type' => 'application/json' })

      transport.get('/me', headers: { 'Authorization' => 'Bearer secret-token', 'Proxy-Authorization' => 'Basic abc123' })

      joined = lines.join("\n")
      refute_includes joined, 'secret-token'
      refute_includes joined, 'abc123'
      assert_includes joined, 'authorization: [REDACTED]'
      assert_includes joined, 'proxy-authorization: [REDACTED]'
    end

    def test_transport_does_not_retry_post_by_default_but_allows_opt_in
      attempts = 0
      WebMock.stub_request(:post, 'https://api.mixin.one/items').to_return do
        attempts += 1
        raise Errno::ECONNRESET, 'connection reset'
      end

      transport = HTTP::Transport.new(url: 'https://api.mixin.one', retry_options: { interval: 0, randomness: 0 })
      assert_raises(MixinBot::ConnectionError) { transport.post('/items', { ok: true }) }
      assert_equal 1, attempts

      attempts = 0
      opt_in = HTTP::Transport.new(url: 'https://api.mixin.one', retry_options: { max: 1, interval: 0, randomness: 0, methods: %i[get post] })
      assert_raises(MixinBot::ConnectionError) { opt_in.post('/items', { ok: true }) }
      assert_equal 2, attempts
    end

    def test_transport_handles_non_seekable_stream_without_retrying
      stream = Object.new
      stream.define_singleton_method(:read) { |_len = nil| '' }
      stream.define_singleton_method(:pos) { raise Errno::ESPIPE, 'Illegal seek' }

      attempts = 0
      WebMock.stub_request(:put, 'https://upload.example/item').to_return do
        attempts += 1
        raise Errno::ECONNRESET, 'reset'
      end

      transport = HTTP::Transport.new(url: 'https://upload.example', retry_options: { max: 2, interval: 0, randomness: 0 })
      assert_raises(MixinBot::ConnectionError) { transport.put('/item', stream) }
      assert_equal 1, attempts
    end

    private

    def with_cleared_proxy_env
      keys = %w[http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY]
      saved = keys.to_h { |k| [k, ENV.fetch(k, nil)] }
      keys.each { |k| ENV.delete(k) }
      yield
    ensure
      saved.each { |k, v| ENV[k] = v }
    end
  end
end

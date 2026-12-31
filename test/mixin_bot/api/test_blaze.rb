# frozen_string_literal: true

require 'test_helper'
require 'mixin_bot/blaze'
require 'base64'
require 'openssl'
require 'socket'

module MixinBot
  ##
  # Offline unit tests for +MixinBot::API::Blaze+ — the +async-websocket+
  # connection entry point (+blaze+ / +blaze_async+), HTTP/HTTPS proxy CONNECT
  # tunnel endpoint, and the seven +blaze_send_*+ helpers.
  #
  # The wire format under test: every +blaze_send_*+ wraps a gzip-compressed
  # JSON envelope of shape
  #   { id: <uuid>, action: "CREATE_MESSAGE", params: { conversation_id: …,
  #     recipient_id: …, message_id: <uuid>, category: …, data_base64: … } }
  # in a +Protocol::WebSocket::BinaryMessage+, writes it to the connection,
  # and flushes. The +data_base64+ payload is
  # +Base64.urlsafe_encode64(json_data, padding: false)+ for the
  # structured-message helpers, or +Base64.urlsafe_encode64(content,
  # padding: false)+ for plain text.
  class TestBlaze < Minitest::Test
    CONV = '00000000-0000-0000-0000-000000000001'
    RECIPIENT = '00000000-0000-0000-0000-000000000002'
    UUID_PATTERN = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

    # Captures everything +.write+ hands it and counts +.flush+ calls, then
    # returns self from +.write+ so helpers can chain.
    class FakeConnection
      attr_reader :frames, :envelopes, :flushes

      def initialize(api)
        @api = api
        @frames = []
        @envelopes = []
        @flushes = 0
      end

      def write(message)
        raise "expected Protocol::WebSocket::BinaryMessage, got #{message.class}" unless message.is_a?(Protocol::WebSocket::BinaryMessage)

        @frames << message
        @envelopes << JSON.parse(@api.ws_message(message.to_str))
        self
      end

      def flush
        @flushes += 1
      end
    end

    def setup
      OfflineConfig.apply!
      @connection = FakeConnection.new(MixinBot.api)
    end

    # =================================================================
    # Connection contract (blaze / blaze_async)
    # =================================================================

    def test_returns_the_connect_result_unchanged
      captured = capture_connect { MixinBot.api.blaze }

      assert_equal :connection, captured[:result]
    end

    def test_builds_the_endpoint_from_the_configured_blaze_host
      captured = capture_connect { MixinBot.api.blaze }

      assert_includes captured[:endpoint].to_s, MixinBot.config.blaze_host
    end

    def test_forces_the_http1_alpn_upgrade_path
      captured = capture_connect { MixinBot.api.blaze }

      assert_equal Async::HTTP::Protocol::HTTP11.names, captured[:endpoint].alpn_protocols
    end

    def test_negotiates_the_mixin_blaze_subprotocol
      captured = capture_connect { MixinBot.api.blaze }

      assert_equal ['Mixin-Blaze-1'], captured[:options][:protocols]
    end

    def test_sends_the_bearer_authorization_and_user_agent_headers
      %i[blaze blaze_async].each do |method_name|
        captured = capture_connect { MixinBot.api.public_send(method_name) }
        headers = captured[:options][:headers]

        assert_match(/\ABearer .+\z/, headers['Authorization'])
        assert_equal "mixin_bot/#{MixinBot::VERSION}", headers['User-Agent']
        assert_match UUID_PATTERN, headers['X-Request-Id']

        token = headers['Authorization'].delete_prefix('Bearer ')
        payload = JSON.parse(MixinBot::Support::Base64.urlsafe_decode64(token.split('.')[1]))
        assert_equal headers['X-Request-Id'], payload['jti']
        assert_equal Digest::SHA256.hexdigest('GET/'), payload['sig']
      end
    end

    def test_passes_the_handler_through_to_the_client
      handler = Class.new(Async::WebSocket::Connection)
      captured = capture_connect { MixinBot.api.blaze(handler: handler) }

      assert_equal handler, captured[:options][:handler]
    end

    def test_defaults_the_handler_to_the_library_connection
      captured = capture_connect { MixinBot.api.blaze }

      assert_equal Async::WebSocket::Connection, captured[:options][:handler]
    end

    def test_forwards_endpoint_options_to_the_endpoint
      captured = capture_connect { MixinBot.api.blaze(endpoint_options: { timeout: 42 }) }

      assert_equal 42, captured[:endpoint].timeout
    end

    def test_forwards_block_to_async_websocket_client
      yielded = nil
      captured = capture_connect do
        MixinBot.api.blaze do |conn|
          yielded = conn
          :block_result
        end
      end

      refute_nil captured[:block]
      assert_equal :connection, yielded
      assert_equal :block_result, captured[:result]
    end

    def test_blaze_async_aliases_blaze_and_forwards_options_and_block
      handler = Class.new(Async::WebSocket::Connection)
      yielded = nil
      captured = capture_connect do
        MixinBot.api.blaze_async(handler: handler, endpoint_options: { timeout: 21 }) do |conn|
          yielded = conn
          :aliased_result
        end
      end

      assert_equal MixinBot::API.instance_method(:blaze), MixinBot::API.instance_method(:blaze_async)
      assert_equal handler, captured[:options][:handler]
      assert_equal 21, captured[:endpoint].timeout
      refute_nil captured[:block]
      assert_equal :connection, yielded
      assert_equal :aliased_result, captured[:result]
    end

    def test_requiring_mixin_bot_loads_neither_faye_nor_eventmachine
      script = <<~RUBY
        require 'mixin_bot'
        leaked = $LOADED_FEATURES.select do |path|
          path.include?('faye') || path.include?('eventmachine')
        end
        warn leaked.join("\n") unless leaked.empty?
        exit(leaked.empty? ? 0 : 1)
      RUBY

      assert system({ 'RUBYOPT' => '-rbundler/setup' }, Gem.ruby, '-Ilib', '-e', script),
             'requiring mixin_bot must not load faye-websocket or eventmachine'
    end

    # =================================================================
    # Proxy tunneling (HttpConnectEndpoint)
    # =================================================================

    def test_uses_direct_endpoint_when_proxy_is_unset
      previous = MixinBot.config.proxy
      MixinBot.config.proxy = nil

      captured = capture_connect { MixinBot.api.blaze }
      underlying = captured[:endpoint].endpoint.endpoint

      refute_instance_of MixinBot::API::Blaze::HttpConnectEndpoint, underlying
    ensure
      MixinBot.config.proxy = previous
    end

    def test_wraps_endpoint_in_http_connect_tunnel_when_proxy_is_set
      previous = MixinBot.config.proxy
      MixinBot.config.proxy = 'http://alice:secret@127.0.0.1:7890'

      captured = capture_connect { MixinBot.api.blaze }
      underlying = captured[:endpoint].endpoint.endpoint

      assert_instance_of MixinBot::API::Blaze::HttpConnectEndpoint, underlying
      assert_equal MixinBot.config.proxy_config, underlying.proxy
      assert_equal "#{MixinBot.config.blaze_host}:443", underlying.authority
    ensure
      MixinBot.config.proxy = previous
    end

    def test_forwards_proxy_ssl_context_to_http_connect_endpoint
      previous = MixinBot.config.proxy
      MixinBot.config.proxy = 'https://127.0.0.1:7890'
      ctx = OpenSSL::SSL::SSLContext.new

      captured = capture_connect { MixinBot.api.blaze(proxy_ssl_context: ctx) }
      underlying = captured[:endpoint].endpoint.endpoint

      assert_instance_of MixinBot::API::Blaze::HttpConnectEndpoint, underlying
      assert_same ctx, underlying.ssl_context
    ensure
      MixinBot.config.proxy = previous
    end

    def test_http_connect_endpoint_uses_custom_ssl_context_for_https_proxy
      server_ctx, cert = self_signed_localhost_tls
      tcp_server = TCPServer.new('127.0.0.1', 0)
      port = tcp_server.addr[1]
      ssl_server = OpenSSL::SSL::SSLServer.new(tcp_server, server_ctx)
      proxy = MixinBot::Proxy.parse("https://bob:pass@localhost:#{port}")

      trusted_store = OpenSSL::X509::Store.new
      trusted_store.add_cert(cert)
      trusted_ctx = OpenSSL::SSL::SSLContext.new
      trusted_ctx.verify_mode = OpenSSL::SSL::VERIFY_PEER
      trusted_ctx.cert_store = trusted_store

      untrusted_ctx = OpenSSL::SSL::SSLContext.new
      untrusted_ctx.verify_mode = OpenSSL::SSL::VERIFY_PEER
      untrusted_ctx.cert_store = OpenSSL::X509::Store.new

      Sync do |task|
        server_task = task.async do
          client = ssl_server.accept
          client.gets("\r\n\r\n")
          client.write("HTTP/1.1 200 Connection Established\r\n\r\n")
          client.close
        end

        endpoint = MixinBot::API::Blaze::HttpConnectEndpoint.new(proxy, 'blaze.mixin.one:443', ssl_context: trusted_ctx)
        socket = endpoint.connect
        socket.close unless socket.closed?
        server_task.wait
      end

      Sync do |task|
        server_task = task.async do
          client = ssl_server.accept
          client.close
        rescue OpenSSL::SSL::SSLError, IOError, Errno::ECONNRESET
          nil
        end

        endpoint = MixinBot::API::Blaze::HttpConnectEndpoint.new(proxy, 'blaze.mixin.one:443', ssl_context: untrusted_ctx)
        assert_raises(OpenSSL::SSL::SSLError) { endpoint.connect }
        server_task.wait
      end
    ensure
      ssl_server&.close
      tcp_server&.close unless tcp_server&.closed?
    end

    def test_http_connect_endpoint_tunnels_over_http_proxy_with_auth
      server = TCPServer.new('127.0.0.1', 0)
      port = server.addr[1]
      proxy = MixinBot::Proxy.parse("http://alice:s3cr3t@127.0.0.1:#{port}")
      received_request = +''

      Sync do |task|
        server_task = task.async do
          client = server.accept
          received_request << client.gets("\r\n\r\n").to_s
          client.write("HTTP/1.1 200 Connection Established\r\n\r\n")
          assert_equal 'ping', client.read(4)
          client.write('pong')
          client.close
        end

        endpoint = MixinBot::API::Blaze::HttpConnectEndpoint.new(proxy, 'blaze.mixin.one:443')
        socket = endpoint.connect
        begin
          socket.write('ping')
          assert_equal 'pong', socket.read(4)
        ensure
          socket.close unless socket.closed?
        end

        server_task.wait
      end

      expected_auth = "Basic #{Base64.strict_encode64('alice:s3cr3t')}"
      assert_includes received_request, "CONNECT blaze.mixin.one:443 HTTP/1.1\r\n"
      assert_includes received_request, "Host: blaze.mixin.one:443\r\n"
      assert_includes received_request, "Proxy-Authorization: #{expected_auth}\r\n"
    ensure
      server&.close
    end

    def test_http_connect_endpoint_raises_on_non_200_proxy_response
      server = TCPServer.new('127.0.0.1', 0)
      port = server.addr[1]
      proxy = MixinBot::Proxy.parse("http://127.0.0.1:#{port}")

      Sync do |task|
        server_task = task.async do
          client = server.accept
          client.gets("\r\n\r\n")
          client.write("HTTP/1.1 407 Proxy Authentication Required\r\n\r\n")
          client.close
        end

        endpoint = MixinBot::API::Blaze::HttpConnectEndpoint.new(proxy, 'blaze.mixin.one:443')
        error = assert_raises(MixinBot::HttpError) { endpoint.connect }
        assert_match(/407/, error.message)

        server_task.wait
      end
    ensure
      server&.close
    end

    def test_http_connect_endpoint_bridges_https_proxy_to_raw_socket
      tcp_server = TCPServer.new('127.0.0.1', 0)
      port = tcp_server.addr[1]
      ssl_server = OpenSSL::SSL::SSLServer.new(tcp_server, self_signed_localhost_context)
      proxy = MixinBot::Proxy.parse("https://bob:pass@localhost:#{port}")
      received_request = +''

      Sync do |task|
        server_task = task.async do
          client = ssl_server.accept
          received_request << client.gets("\r\n\r\n").to_s
          client.write("HTTP/1.1 200 Connection Established\r\n\r\n")
          assert_equal 'hello-https', client.read(11)
          client.write('world-https')
          client.close
        end

        endpoint = MixinBot::API::Blaze::HttpConnectEndpoint.new(proxy, 'blaze.mixin.one:443')
        socket = endpoint.connect
        begin
          assert_kind_of ::Socket, socket
          # Ensure Ruby OpenSSL accepts the bridged socket as a File/Socket (not an SSLSocket).
          wrapper = OpenSSL::SSL::SSLSocket.new(socket)
          assert_instance_of OpenSSL::SSL::SSLSocket, wrapper

          socket.write('hello-https')
          assert_equal 'world-https', socket.read(11)
        ensure
          socket.close unless socket.closed?
        end

        server_task.wait
      end

      assert_includes received_request, "CONNECT blaze.mixin.one:443 HTTP/1.1\r\n"
      assert_includes received_request, "Proxy-Authorization: Basic #{Base64.strict_encode64('bob:pass')}\r\n"
    ensure
      ssl_server&.close
      tcp_server&.close unless tcp_server&.closed?
    end

    # =================================================================
    # blaze_send_plain_text
    # =================================================================

    def test_plain_text_sends_a_create_message_envelope
      MixinBot.api.blaze_send_plain_text(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        content: 'hello'
      )

      assert_equal 1, @connection.envelopes.length
      env = @connection.envelopes.first

      assert_equal 'CREATE_MESSAGE', env['action']
      assert_match UUID_PATTERN, env['id']

      params = env['params']
      assert_equal CONV, params['conversation_id']
      assert_equal RECIPIENT, params['recipient_id']
      assert_match UUID_PATTERN, params['message_id']
      assert_equal 'PLAIN_TEXT', params['category']

      decoded = Base64.urlsafe_decode64(params['data_base64'])
      assert_equal 'hello', decoded
    end

    def test_plain_text_coerces_non_string_content_to_string
      MixinBot.api.blaze_send_plain_text(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        content: 42
      )

      decoded = Base64.urlsafe_decode64(@connection.envelopes.first['params']['data_base64'])
      assert_equal '42', decoded
    end

    def test_plain_text_emits_a_fresh_message_id_per_call
      MixinBot.api.blaze_send_plain_text(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        content: 'a'
      )
      MixinBot.api.blaze_send_plain_text(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        content: 'b'
      )

      ids = @connection.envelopes.map { |e| e['params']['message_id'] }
      refute_equal ids[0], ids[1]
    end

    def test_plain_text_payload_is_urlsafe_base64_without_padding
      MixinBot.api.blaze_send_plain_text(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        content: 'pad?'
      )

      data_b64 = @connection.envelopes.first['params']['data_base64']
      refute_includes data_b64, '='
      # urlsafe alphabet uses '-' / '_' instead of '+' / '/'.
      assert_equal Base64.urlsafe_encode64('pad?', padding: false), data_b64
    end

    # =================================================================
    # blaze_send_post — documented as an alias of blaze_send_plain_text
    # =================================================================

    def test_post_payload_is_byte_equivalent_to_plain_text
      MixinBot.api.blaze_send_plain_text(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        content: 'a post'
      )
      MixinBot.api.blaze_send_post(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        content: 'a post'
      )

      # Each call gets a fresh envelope + message UUID, so the envelopes are
      # not whole-object equal; but the JSON payload + category + base64
      # body must be identical.
      e0 = @connection.envelopes[0]['params']
      e1 = @connection.envelopes[1]['params']
      assert_equal e0['category'], e1['category']
      assert_equal e0['data_base64'], e1['data_base64']
      assert_equal e0['conversation_id'], e1['conversation_id']
      assert_equal e0['recipient_id'], e1['recipient_id']
    end

    # =================================================================
    # blaze_send_recall_message
    # =================================================================

    def test_recall_wraps_message_id_in_json_data
      MixinBot.api.blaze_send_recall_message(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        message_id: 'recalled-message-uuid'
      )

      params = @connection.envelopes.first['params']
      assert_equal 'MESSAGE_RECALL', params['category']

      decoded = Base64.urlsafe_decode64(params['data_base64'])
      assert_equal({ 'message_id' => 'recalled-message-uuid' }, JSON.parse(decoded))
    end

    def test_recall_envelope_message_id_differs_from_recalled_id
      MixinBot.api.blaze_send_recall_message(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        message_id: 'recalled-message-uuid'
      )

      params = @connection.envelopes.first['params']
      # The envelope's message_id is a fresh UUID for the RECALL action itself,
      # not the recalled message — caller passes the recalled id in `data`.
      refute_equal 'recalled-message-uuid', params['message_id']
      assert_match UUID_PATTERN, params['message_id']
    end

    # =================================================================
    # blaze_send_contact
    # =================================================================

    def test_contact_wraps_user_id_in_json_data
      MixinBot.api.blaze_send_contact(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        contact_id: TEST_UID_2
      )

      params = @connection.envelopes.first['params']
      assert_equal 'PLAIN_CONTACT', params['category']

      decoded = Base64.urlsafe_decode64(params['data_base64'])
      assert_equal({ 'user_id' => TEST_UID_2 }, JSON.parse(decoded))
    end

    # =================================================================
    # blaze_send_app_card
    # =================================================================

    def test_app_card_packs_all_four_fields_into_json_data
      MixinBot.api.blaze_send_app_card(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        title: 'T',
        description: 'D',
        action: 'https://example.com/x',
        icon_url: 'https://example.com/i.png'
      )

      params = @connection.envelopes.first['params']
      assert_equal 'APP_CARD', params['category']

      decoded = Base64.urlsafe_decode64(params['data_base64'])
      assert_equal(
        {
          'title' => 'T',
          'description' => 'D',
          'action' => 'https://example.com/x',
          'icon_url' => 'https://example.com/i.png'
        },
        JSON.parse(decoded)
      )
    end

    def test_app_card_preserves_field_order_in_json
      MixinBot.api.blaze_send_app_card(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        title: 'T',
        description: 'D',
        action: 'A',
        icon_url: 'I'
      )

      decoded = Base64.urlsafe_decode64(@connection.envelopes.first['params']['data_base64'])
      # +Hash#to_json+ preserves insertion order in modern Ruby; the helper
      # builds the hash in keyword order so the on-wire JSON keys follow.
      assert_equal %w[title description action icon_url], JSON.parse(decoded).keys
    end

    def test_app_card_includes_cover_url_and_actions_when_given
      MixinBot.api.blaze_send_app_card(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        title: 'T',
        description: 'D',
        action: 'https://example.com/x',
        icon_url: 'https://example.com/i.png',
        cover_url: 'https://example.com/cover.png',
        actions: [{ 'label' => 'Open', 'color' => '#0000FF', 'action' => 'https://example.com/open' }]
      )

      decoded = Base64.urlsafe_decode64(@connection.envelopes.first['params']['data_base64'])
      assert_equal(
        {
          'title' => 'T',
          'description' => 'D',
          'action' => 'https://example.com/x',
          'icon_url' => 'https://example.com/i.png',
          'cover_url' => 'https://example.com/cover.png',
          'actions' => [{ 'label' => 'Open', 'color' => '#0000FF', 'action' => 'https://example.com/open' }]
        },
        JSON.parse(decoded)
      )
    end

    def test_app_card_omits_cover_url_and_actions_when_absent
      MixinBot.api.blaze_send_app_card(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        title: 'T',
        description: 'D',
        action: 'A',
        icon_url: 'I'
      )

      decoded = JSON.parse(Base64.urlsafe_decode64(@connection.envelopes.first['params']['data_base64']))
      refute decoded.key?('cover_url')
      refute decoded.key?('actions')
    end

    # =================================================================
    # blaze_send_app_button (single-button form)
    # =================================================================

    def test_app_button_wraps_a_single_button_array_in_json_data
      MixinBot.api.blaze_send_app_button(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        label: 'Tap',
        action: 'https://example.com/x',
        color: '#FF0000'
      )

      params = @connection.envelopes.first['params']
      assert_equal 'APP_BUTTON_GROUP', params['category']

      decoded = Base64.urlsafe_decode64(params['data_base64'])
      assert_equal(
        [{ 'label' => 'Tap', 'action' => 'https://example.com/x', 'color' => '#FF0000' }],
        JSON.parse(decoded)
      )
    end

    # =================================================================
    # blaze_send_group_app_button (multi-button form)
    # =================================================================

    def test_group_app_button_emits_buttons_array_verbatim
      buttons = [
        { label: 'Yes', action: 'yes',  color: '#0F0' },
        { label: 'No',  action: 'no',   color: '#F00' }
      ]
      MixinBot.api.blaze_send_group_app_button(
        @connection,
        conversation_id: CONV,
        recipient_id: RECIPIENT,
        buttons: buttons
      )

      params = @connection.envelopes.first['params']
      assert_equal 'APP_BUTTON_GROUP', params['category']

      decoded = Base64.urlsafe_decode64(params['data_base64'])
      expected = buttons.map { |b| b.transform_keys(&:to_s) }
      assert_equal expected, JSON.parse(decoded)
    end

    def test_group_app_button_uses_same_category_as_single_button_form
      MixinBot.api.blaze_send_app_button(
        @connection, conversation_id: CONV, recipient_id: RECIPIENT,
                     label: 'a', action: 'a', color: '#000'
      )
      MixinBot.api.blaze_send_group_app_button(
        @connection, conversation_id: CONV, recipient_id: RECIPIENT,
                     buttons: [{ label: 'b', action: 'b', color: '#000' }]
      )

      cats = @connection.envelopes.map { |e| e['params']['category'] }
      assert_equal %w[APP_BUTTON_GROUP APP_BUTTON_GROUP], cats
    end

    # =================================================================
    # Wire-format invariants shared by every helper
    # =================================================================

    def test_every_helper_emits_a_flushed_gzipped_binary_message
      helpers = %i[
        blaze_send_plain_text
        blaze_send_recall_message
        blaze_send_contact
        blaze_send_app_card
        blaze_send_app_button
        blaze_send_group_app_button
      ]

      helpers.each do |m|
        args = base_args_for(m)
        MixinBot.api.public_send(m, @connection, **args)
      end

      assert_equal helpers.length, @connection.frames.length
      assert_equal helpers.length, @connection.flushes
      @connection.frames.each do |frame|
        assert_instance_of Protocol::WebSocket::BinaryMessage, frame
        payload = frame.to_str
        assert_equal Encoding::ASCII_8BIT, payload.encoding
        # Sanity: gzip magic number (0x1f 0x8b) is the first two bytes.
        assert payload.start_with?("\x1f\x8b".b), 'frame payload must start with gzip magic bytes'
      end
    end

    def test_every_helper_uses_create_message_action
      helpers = %i[
        blaze_send_plain_text
        blaze_send_recall_message
        blaze_send_contact
        blaze_send_app_card
        blaze_send_app_button
        blaze_send_group_app_button
      ]

      helpers.each do |m|
        MixinBot.api.public_send(m, @connection, **base_args_for(m))
      end

      actions = @connection.envelopes.map { |e| e['action'] }
      assert helpers.length.times.all? { |i| actions[i] == 'CREATE_MESSAGE' },
             "all helpers must use action=CREATE_MESSAGE, got #{actions.inspect}"
    end

    def test_every_helper_assigns_a_unique_envelope_id
      helpers = %i[
        blaze_send_plain_text
        blaze_send_recall_message
        blaze_send_contact
        blaze_send_app_card
        blaze_send_app_button
        blaze_send_group_app_button
      ]

      helpers.each do |m|
        MixinBot.api.public_send(m, @connection, **base_args_for(m))
      end

      ids = @connection.envelopes.map { |e| e['id'] }
      assert_equal ids.uniq.length, ids.length, 'each call should mint a fresh envelope id'
      ids.each { |id| assert_match UUID_PATTERN, id }
    end

    private

    def capture_connect(&call)
      captured = {}
      original = Async::WebSocket::Client.method(:connect)
      stub = lambda do |endpoint, **options, &blk|
        captured[:endpoint] = endpoint
        captured[:options] = options
        captured[:block] = blk
        blk ? blk.call(:connection) : :connection
      end

      Async::WebSocket::Client.define_singleton_method(:connect, stub)
      captured[:result] = call.call
      captured
    ensure
      Async::WebSocket::Client.define_singleton_method(:connect, original)
    end

    def self_signed_localhost_context
      self_signed_localhost_tls.first
    end

    def self_signed_localhost_tls
      key = OpenSSL::PKey::RSA.new(2048)
      cert = OpenSSL::X509::Certificate.new
      cert.version = 2
      cert.serial = 1
      cert.subject = OpenSSL::X509::Name.parse('/CN=localhost')
      cert.issuer = cert.subject
      cert.public_key = key.public_key
      cert.not_before = Time.now - 60
      cert.not_after = Time.now + 3600
      ef = OpenSSL::X509::ExtensionFactory.new
      ef.subject_certificate = cert
      ef.issuer_certificate = cert
      cert.add_extension(ef.create_extension('basicConstraints', 'CA:TRUE', true))
      cert.add_extension(ef.create_extension('subjectAltName', 'DNS:localhost', false))
      cert.sign(key, OpenSSL::Digest.new('SHA256'))

      ctx = OpenSSL::SSL::SSLContext.new
      ctx.cert = cert
      ctx.key = key
      [ctx, cert]
    end

    # Per-helper argument map for the invariant tests above.
    def base_args_for(helper)
      {
        blaze_send_plain_text: {
          conversation_id: CONV, recipient_id: RECIPIENT, content: 'hi'
        },
        blaze_send_recall_message: {
          conversation_id: CONV, recipient_id: RECIPIENT, message_id: 'mid'
        },
        blaze_send_contact: {
          conversation_id: CONV, recipient_id: RECIPIENT, contact_id: TEST_UID_2
        },
        blaze_send_app_card: {
          conversation_id: CONV, recipient_id: RECIPIENT,
          title: 't', description: 'd', action: 'a', icon_url: 'i'
        },
        blaze_send_app_button: {
          conversation_id: CONV, recipient_id: RECIPIENT,
          label: 'l', action: 'a', color: '#000'
        },
        blaze_send_group_app_button: {
          conversation_id: CONV, recipient_id: RECIPIENT,
          buttons: [{ label: 'l', action: 'a', color: '#000' }]
        }
      }[helper]
    end
  end
end

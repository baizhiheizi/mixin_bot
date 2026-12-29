# frozen_string_literal: true

module MixinBot
  class API
    # Fiber-based Blaze WebSocket client built on +async-websocket+.
    #
    # Connects to +wss://<blaze_host>/+ using the +Mixin-Blaze-1+ subprotocol,
    # Bearer JWT, and User-Agent headers, forcing the HTTP/1 upgrade path via
    # ALPN. The frame codec (+ws_message+, +write_ws_message+,
    # +list_pending_message+, +acknowledge_message_receipt+) is shared across
    # connections.
    #
    # Wire notes:
    # - *Send*: the +blaze_send_*+ helpers wrap gzipped byte arrays from
    #   +write_ws_message+ in +Protocol::WebSocket::BinaryMessage+, write them
    #   to the connection, and call +flush+.
    # - *Read*: +connection.read+ returns a +Protocol::WebSocket::Message+ (or
    #   +nil+ after a clean close); pass +message.to_str+ into +ws_message+.
    # - *Keepalive*: client pings are the caller's job (see
    #   {MixinBot::Blaze::Reactor} and +examples/blaze.rb+); server pings are
    #   auto-replied by the protocol layer.
    #
    # Sends nothing on open — the caller sends +list_pending_message+ first.
    # No per-IO read timeout by default: quiet-but-healthy connections are
    # legitimate; liveness is the caller's policy.
    module Blaze
      # Connects to Blaze via +Async::WebSocket::Client.connect+.
      #
      # Without a block, returns the connected +Async::WebSocket::Connection+
      # (wrapped in +ClientCloseDecorator+); with a block, yields the
      # connection and closes it when the block exits.
      #
      # +handler:+ is yield-through so the caller can supply an
      # +Async::WebSocket::Connection+ subclass (e.g. one that correlates
      # PONG frames). +endpoint_options:+ are forwarded to
      # +Async::HTTP::Endpoint.parse+. +proxy_ssl_context:+ supplies a custom
      # +OpenSSL::SSL::SSLContext+ for the TLS handshake with an +https://+
      # CONNECT proxy. Prefer not passing +timeout:+ in +endpoint_options:+: it
      # becomes the socket's per-read timeout, so a quiet-but-healthy
      # connection dies when no frame arrives within that window. Bound the
      # connect phase at the call site instead (see
      # MixinBot::Blaze::Reactor#connect!).
      def blaze(handler: nil, endpoint_options: {}, proxy_ssl_context: nil, &)
        require 'mixin_bot/blaze'
        handler ||= Async::WebSocket::Connection
        access_token = access_token('GET', '/', '')
        authorization = format('Bearer %<access_token>s', access_token:)
        url = format('wss://%<host>s/', host: config.blaze_host)
        opts = {
          # Force the HTTP/1 upgrade path: avoids the RFC 8441 (h2 CONNECT)
          # route, which not every gateway negotiates the same way.
          alpn_protocols: Async::HTTP::Protocol::HTTP11.names,
          **endpoint_options
        }

        endpoint =
          if config.proxy_config
            target_uri = URI.parse(url)
            target_host = opts[:hostname] || target_uri.host
            target_port = opts[:port] || target_uri.port || 443
            tunnel = HttpConnectEndpoint.new(
              config.proxy_config,
              "#{target_host}:#{target_port}",
              ssl_context: proxy_ssl_context,
              timeout: opts[:timeout]
            )
            Async::HTTP::Endpoint.parse(url, tunnel, **opts)
          else
            Async::HTTP::Endpoint.parse(url, **opts)
          end

        Async::WebSocket::Client.connect(
          endpoint,
          protocols: ['Mixin-Blaze-1'],
          headers: { 'Authorization' => authorization, 'User-Agent' => "mixin_bot/#{MixinBot::VERSION}" },
          handler: handler,
          &
        )
      end
      alias blaze_async blaze

      def blaze_send_plain_text(connection, conversation_id:, recipient_id:, content:)
        write_blaze_frame(
          connection,
          write_ws_message(
            params: {
              conversation_id:,
              recipient_id:,
              message_id: SecureRandom.uuid,
              category: 'PLAIN_TEXT',
              data_base64: MixinBot::Support::Base64.urlsafe_encode64(content.to_s, padding: false)
            }
          )
        )
      end

      def blaze_send_recall_message(connection, conversation_id:, recipient_id:, message_id:)
        data = { message_id: }.to_json
        write_blaze_frame(
          connection,
          write_ws_message(
            params: {
              conversation_id:,
              recipient_id:,
              message_id: SecureRandom.uuid,
              category: 'MESSAGE_RECALL',
              data_base64: MixinBot::Support::Base64.urlsafe_encode64(data, padding: false)
            }
          )
        )
      end

      def blaze_send_post(connection, conversation_id:, recipient_id:, content:)
        blaze_send_plain_text(connection, conversation_id:, recipient_id:, content:)
      end

      def blaze_send_contact(connection, conversation_id:, recipient_id:, contact_id:)
        data = { user_id: contact_id }.to_json
        write_blaze_frame(
          connection,
          write_ws_message(
            params: {
              conversation_id:,
              recipient_id:,
              message_id: SecureRandom.uuid,
              category: 'PLAIN_CONTACT',
              data_base64: MixinBot::Support::Base64.urlsafe_encode64(data, padding: false)
            }
          )
        )
      end

      # mirrors the upstream APP_CARD fields
      def blaze_send_app_card(connection, conversation_id:, recipient_id:, title:, description:, action:, icon_url:, # rubocop:disable Metrics/ParameterLists
                              cover_url: nil, actions: nil)
        data = { title:, description:, action:, icon_url:, cover_url:, actions: }.compact.to_json
        write_blaze_frame(
          connection,
          write_ws_message(
            params: {
              conversation_id:,
              recipient_id:,
              message_id: SecureRandom.uuid,
              category: 'APP_CARD',
              data_base64: MixinBot::Support::Base64.urlsafe_encode64(data, padding: false)
            }
          )
        )
      end

      def blaze_send_app_button(connection, conversation_id:, recipient_id:, label:, action:, color:)
        data = [{ label:, action:, color: }].to_json
        write_blaze_frame(
          connection,
          write_ws_message(
            params: {
              conversation_id:,
              recipient_id:,
              message_id: SecureRandom.uuid,
              category: 'APP_BUTTON_GROUP',
              data_base64: MixinBot::Support::Base64.urlsafe_encode64(data, padding: false)
            }
          )
        )
      end

      def blaze_send_group_app_button(connection, conversation_id:, recipient_id:, buttons:)
        data = buttons.to_json
        write_blaze_frame(
          connection,
          write_ws_message(
            params: {
              conversation_id:,
              recipient_id:,
              message_id: SecureRandom.uuid,
              category: 'APP_BUTTON_GROUP',
              data_base64: MixinBot::Support::Base64.urlsafe_encode64(data, padding: false)
            }
          )
        )
      end

      private

      def write_blaze_frame(connection, bytes)
        require 'mixin_bot/blaze'
        payload = bytes.is_a?(Array) ? bytes.pack('C*') : bytes.to_s
        connection.write Protocol::WebSocket::BinaryMessage.new(payload)
        connection.flush if connection.respond_to?(:flush)
        connection
      end
    end
  end
end

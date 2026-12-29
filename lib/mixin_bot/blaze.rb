# frozen_string_literal: true

# Opt-in Blaze WebSocket runtime, Reactor, Router, and HTTP CONNECT proxy tunnel.
#
# Requires the optional +async-websocket+ gem (and its +async+ / +protocol-websocket+
# transitive dependencies):
#
#   gem 'async-websocket', '~> 0.30'
#
# Load with:
#
#   require 'mixin_bot/blaze'
#
require 'mixin_bot'

begin
  require 'async'
  require 'async/http/endpoint'
  require 'async/http/protocol/http11'
  require 'async/websocket/client'
  require 'io/endpoint/generic'
  require 'protocol/websocket'
  require 'socket'
  require 'uri'
rescue LoadError => e
  raise LoadError,
        "Blaze requires the async-websocket gem (add `gem 'async-websocket', '~> 0.30'` to your Gemfile). (#{e.message})"
end

require 'openssl'

module MixinBot
  class API
    module Blaze
      # Underlying IO endpoint that opens an HTTP/1.1 CONNECT tunnel through an
      # HTTP/HTTPS proxy so +Async::HTTP::Endpoint+ can wrap the tunneled
      # connection in TLS for +wss://+ targets.
      class HttpConnectEndpoint < ::IO::Endpoint::Generic
        MAX_HEADER_BYTES = 16_384

        attr_reader :proxy, :authority, :ssl_context

        def initialize(proxy, authority, ssl_context: nil, **)
          super(**)
          @proxy = proxy
          @authority = authority
          @ssl_context = ssl_context
        end

        def to_s
          "http-connect:#{@proxy.origin}->#{@authority}"
        end

        def inspect
          "#<#{self.class} proxy=#{@proxy.origin} authority=#{@authority}>"
        end

        def connect(_wrapper = nil)
          socket = open_tunnel
          return socket unless block_given?

          begin
            yield socket
          ensure
            close_quietly(socket)
          end
        end

        private

        def open_tunnel
          proxy_opts = { alpn_protocols: Async::HTTP::Protocol::HTTP11.names }
          proxy_opts[:timeout] = timeout if timeout
          proxy_opts[:ssl_context] = @ssl_context if @ssl_context && @proxy.https?

          socket = Async::HTTP::Endpoint.parse(@proxy.origin, **proxy_opts).connect
          begin
            write_connect_request(socket)
            read_connect_response!(socket)
          rescue StandardError
            close_quietly(socket)
            raise
          end

          @proxy.https? ? bridge_ssl_socket(socket) : socket
        end

        def write_connect_request(socket)
          lines = ["CONNECT #{@authority} HTTP/1.1"]
          @proxy.connect_headers(@authority).each do |name, value|
            lines << "#{name}: #{value}"
          end
          lines << '' << ''
          write_all(socket, lines.join("\r\n"))
        end

        def write_all(socket, data)
          bytes_written = 0
          while bytes_written < data.bytesize
            written = socket.write(data.byteslice(bytes_written..))
            bytes_written += written
          end
        end

        def read_connect_response!(socket)
          buffer = +''
          loop do
            chunk = socket.readpartial(1)
            buffer << chunk
            raise MixinBot::HttpError, 'Proxy CONNECT response headers exceeded 16KB limit' if buffer.bytesize > MAX_HEADER_BYTES
            break if buffer.end_with?("\r\n\r\n", "\n\n")
          end

          status_line = buffer.lines.first.to_s.strip
          return if status_line.match?(%r{\AHTTP/1\.[01]\s+200\b}i)

          raise MixinBot::HttpError, "Proxy CONNECT tunnel to #{@authority} failed: #{status_line}"
        rescue EOFError
          raise MixinBot::HttpError, "Proxy closed connection during CONNECT tunnel to #{@authority}"
        end

        # OpenSSL::SSL::SSLSocket rejects another SSLSocket as its underlying IO
        # (TypeError: expected File), so an HTTPS proxy tunnel must be bridged
        # over a Unix socket pair before the target SSL handshake wraps it.
        def bridge_ssl_socket(ssl_socket)
          head, tail = ::Socket.pair(::Socket::AF_UNIX, ::Socket::SOCK_STREAM)
          state = { writer_finished: false, reader_task: nil }

          pump_reader = lambda do |*|
            pump_stream(ssl_socket, head)
          ensure
            close_write_quietly(head)
            if state[:writer_finished]
              close_quietly(head)
              close_quietly(ssl_socket)
            end
          end

          pump_writer = lambda do |*|
            pump_stream(head, ssl_socket)
          ensure
            state[:writer_finished] = true
            reader_task = state[:reader_task]
            reader_task.stop if reader_task.respond_to?(:stop) && !reader_task.finished?
            close_quietly(head)
            close_quietly(ssl_socket)
          end

          if Async::Task.current?
            parent = Async::Task.current
            state[:reader_task] = parent.async(transient: true, &pump_reader)
            parent.async(transient: true, &pump_writer)
          else
            Thread.new(&pump_reader)
            Thread.new(&pump_writer)
          end

          tail
        end

        def pump_stream(source, dest)
          loop do
            chunk = source.readpartial(16_384)
            write_all(dest, chunk)
          end
        rescue IOError, Errno::EPIPE, Errno::ECONNRESET, Errno::EBADF, OpenSSL::SSL::SSLError
          nil
        end

        def close_write_quietly(io)
          io.close_write unless io.closed?
        rescue StandardError
          nil
        end

        def close_quietly(io)
          io.close unless io.closed?
        rescue StandardError
          nil
        end
      end
    end
  end
end

require_relative 'blaze/reactor'
require_relative 'blaze/router'

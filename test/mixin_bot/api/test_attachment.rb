# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestAttachment < Minitest::Test
    include WebMock::API

    def test_create_attachment
      r = MixinBot.api.create_attachment
      assert r['data']['type'] == 'attachment'
    end

    def test_upload_attachment
      path = File.expand_path('../../fixtures/Mixin.png', __dir__)
      expected = File.binread(path)
      file = File.open(path, 'rb')
      r = MixinBot.api.upload_attachment(file)
      assert r['attachment_id']
      assert r['view_url']
      assert_requested(:put, 'https://offline-upload.test/put', times: 1) do |req|
        req.headers['Content-Type'] == 'application/octet-stream' &&
          req.headers['X-Amz-Acl'] == 'public-read' &&
          req.headers['Content-Length'] == expected.bytesize.to_s &&
          req.body.b == expected
      end
    ensure
      file&.close
    end

    def test_upload_attachment_accepts_string_io_and_binary_string
      payload = "raw-binary-\x00\xFF".b
      [StringIO.new(payload), payload].each do |input|
        WebMock.reset_executed_requests!
        r = MixinBot.api.upload_attachment(input)
        assert r['attachment_id']
        assert_requested(:put, 'https://offline-upload.test/put', times: 1) do |req|
          req.headers['Content-Type'] == 'application/octet-stream' &&
            req.headers['X-Amz-Acl'] == 'public-read' &&
            req.headers['Content-Length'] == payload.bytesize.to_s &&
            req.body.b == payload
        end
      end
    end

    def test_upload_attachment_handles_positioned_stream_and_rewinds_to_start_pos_on_retry
      full = 'prefix-body-data'.b
      stream = StringIO.new(full)
      stream.seek(7)
      expected = 'body-data'.b

      attempts = 0
      WebMock.stub_request(:put, 'https://offline-upload.test/put').to_return do |req|
        attempts += 1
        raise Errno::ECONNRESET, 'reset once' if attempts == 1

        assert_equal expected.bytesize.to_s, req.headers['Content-Length']
        assert_equal expected, req.body.b
        { status: 200, body: '', headers: {} }
      end

      r = MixinBot.api.upload_attachment(stream)
      assert r['attachment_id']
      assert_equal 2, attempts
    end

    def test_attachment
      attachment = MixinBot.api.create_attachment
      attachment_id = attachment['data']['attachment_id']
      r = MixinBot.api.attachment(attachment_id)
      assert r['data']['attachment_id'] == attachment_id
    end

    def test_upload_attachment_passes_configured_proxy_to_transport
      previous_proxy = MixinBot.config.proxy
      MixinBot.config.proxy = 'http://alice:secret@127.0.0.1:7890'

      captured_options = nil
      original_new = HTTP::Transport.method(:new)
      HTTP::Transport.define_singleton_method(:new) do |**kwargs|
        captured_options = kwargs if kwargs[:url] == 'https://offline-upload.test/put'
        original_new.call(**kwargs)
      end

      file = File.open(File.expand_path('../../fixtures/Mixin.png', __dir__), 'rb')
      r = MixinBot.api.upload_attachment(file)

      assert r['attachment_id']
      assert_equal URI.parse('http://127.0.0.1:7890').normalize, captured_options[:proxy].uri
      assert_equal 'alice', captured_options[:proxy].user
      assert_equal 'secret', captured_options[:proxy].password
    ensure
      file&.close
      HTTP::Transport.define_singleton_method(:new, original_new) if original_new
      MixinBot.config.proxy = previous_proxy
    end
  end
end

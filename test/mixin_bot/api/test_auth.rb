# frozen_string_literal: true

require 'test_helper'
require 'stringio'

module MixinBot
  class TestAuth < Minitest::Test
    include WebMock::API

    class FakeAuthConnection
      attr_reader :frames, :flushes, :closed

      def initialize(response:, api:)
        @response = response
        @api = api
        @frames = []
        @flushes = 0
        @closed = false
      end

      def write(message)
        @frames << message
      end

      def flush
        @flushes += 1
      end

      def read
        return nil if @response.nil?

        io = StringIO.new
        gzip = Zlib::GzipWriter.new(io)
        gzip.write(@response.to_json)
        gzip.close
        Protocol::WebSocket::BinaryMessage.new(io.string)
      end

      def close
        @closed = true
      end

      def sent_envelopes
        @frames.map { |frame| JSON.parse(@api.ws_message(frame.to_str)) }
      end
    end

    def setup
      @opponent_app_id = '54ca315c-d936-4158-97ef-04ab003a60ac'
    end

    def test_request_oauth
      url = MixinBot.api.request_oauth
      assert url.start_with? "https://mixin.one/oauth/authorize?client_id=#{MixinBot.config.app_id}"
    end

    def test_authorization_data
      data = MixinBot.api.authorization_data @opponent_app_id
      refute_nil data
    end

    def test_real_authorization_data_sends_refresh_oauth_code_flushes_and_closes
      api = MixinBot::API.new
      payload = { 'data' => { 'authorization_id' => 'auth-123', 'scopes' => ['PROFILE:READ'] } }
      conn = FakeAuthConnection.new(response: payload, api: api)

      result = nil
      with_singleton_methods(api, blaze: -> { conn }) do
        result = AUTHORIZATION_DATA.bind_call(api, @opponent_app_id, ['PROFILE:READ'], 'verifier-xyz')
      end

      assert_equal payload['data'], result
      assert_equal 1, conn.frames.size
      assert_instance_of Protocol::WebSocket::BinaryMessage, conn.frames.first
      assert_equal 1, conn.flushes
      assert conn.closed

      sent = conn.sent_envelopes.first
      assert_equal 'REFRESH_OAUTH_CODE', sent['action']
      assert_equal @opponent_app_id, sent.dig('params', 'client_id')
      assert_equal 'PROFILE:READ', sent.dig('params', 'scope')
      assert_equal MixinBot.utils.oauth_code_challenge('verifier-xyz'), sent.dig('params', 'code_challenge')
    end

    def test_real_authorization_data_raises_request_error_and_closes
      api = MixinBot::API.new
      conn = FakeAuthConnection.new(response: { 'error' => { 'code' => 400, 'description' => 'bad' } }, api: api)

      with_singleton_methods(api, blaze: -> { conn }) do
        assert_raises(MixinBot::RequestError) do
          AUTHORIZATION_DATA.bind_call(api, @opponent_app_id, ['PROFILE:READ'])
        end
      end

      assert conn.closed
    end

    def test_real_authorization_data_raises_http_error_on_early_close
      api = MixinBot::API.new
      conn = FakeAuthConnection.new(response: nil, api: api)

      with_singleton_methods(api, blaze: -> { conn }) do
        error = assert_raises(MixinBot::HttpError) do
          AUTHORIZATION_DATA.bind_call(api, @opponent_app_id, ['PROFILE:READ'])
        end
        assert_match(/closed/i, error.message)
      end

      assert conn.closed
    end

    def test_oauth_code_params_derives_challenge_from_verifier
      params = MixinBot.api.oauth_code_params(
        app_id: @opponent_app_id,
        scope: 'PROFILE:READ',
        code_verifier: 'test-verifier-123'
      )

      assert_equal @opponent_app_id, params[:client_id]
      assert_equal 'PROFILE:READ', params[:scope]
      assert_equal MixinBot.utils.oauth_code_challenge('test-verifier-123'), params[:code_challenge]
    end

    def test_oauth_code_params_keeps_empty_challenge_without_verifier
      params = MixinBot.api.oauth_code_params(app_id: @opponent_app_id, scope: 'PROFILE:READ')

      assert_equal '', params[:code_challenge]
      assert_equal '', params[:authorization_id]
    end

    def test_authorize_code
      r = MixinBot.api.authorize_code(
        app_id: @opponent_app_id,
        pin: PIN_CODE
      )
      refute_nil r
    end

    def test_authorizations
      r = MixinBot.api.authorizations
      refute_nil r['data']
    end

    def test_revoke_authorization
      r = MixinBot.api.revoke_authorization(@opponent_app_id)
      assert r['data']
    end

    def test_oauth_token_sends_code_verifier_when_given
      MixinBot.api.oauth_token('test-code', code_verifier: 'my-verifier')

      assert_requested :post, 'https://api.mixin.one/oauth/token',
                       body: hash_including('code' => 'test-code', 'code_verifier' => 'my-verifier')
    end

    def test_oauth_token_omits_code_verifier_when_absent
      MixinBot.api.oauth_token('test-code')

      assert_requested :post, 'https://api.mixin.one/oauth/token', body: hash_excluding('code_verifier')
    end

    def test_authorize_code_accepts_string_scope
      r = MixinBot.api.authorize_code(app_id: @opponent_app_id, pin: PIN_CODE, scope: 'PROFILE:READ CODE:READ')

      refute_nil r
    end
  end
end

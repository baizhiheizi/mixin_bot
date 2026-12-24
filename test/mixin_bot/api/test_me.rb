# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class TestMe < Minitest::Test
    def setup
    end

    def test_me
      r = MixinBot.api.me
      assert r['data']['user_id'] == MixinBot.config.app_id
    end

    def test_update_me
      r = MixinBot.api.update_me(full_name: 'MixinBot')

      assert r['data']['full_name'] == 'MixinBot'
    end

    def test_update_me_forwards_biography_and_omits_nil_keys
      captured = nil
      WebMock.stub_request(:post, 'https://api.mixin.one/me').to_return do |request|
        captured = request
        {
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => { 'user_id' => MixinBot.config.app_id, 'biography' => 'Hello Mixin' }, 'error' => nil)
        }
      end

      r = MixinBot.api.update_me(biography: 'Hello Mixin', access_token: 'tok')

      assert_equal 'Hello Mixin', r['data']['biography']
      assert_equal({ 'biography' => 'Hello Mixin' }, JSON.parse(captured.body))
      assert_equal 'Bearer tok', captured.headers['Authorization']
    end

    def test_update_me_omits_nil_biography_and_avatar
      captured = nil
      WebMock.stub_request(:post, 'https://api.mixin.one/me').to_return do |request|
        captured = request
        {
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => { 'user_id' => MixinBot.config.app_id, 'full_name' => 'MixinBot' }, 'error' => nil)
        }
      end

      MixinBot.api.update_me(full_name: 'MixinBot', avatar_base64: nil, biography: nil)

      assert_equal({ 'full_name' => 'MixinBot' }, JSON.parse(captured.body))
    end

    def test_friends
      r = MixinBot.api.friends
      assert r['data'].is_a?(Array)
    end

    def test_safe_me
      r = MixinBot.api.safe_me
      assert r['data']['user_id'] == MixinBot.config.app_id
    end

    def test_blocking_users
      r = MixinBot.api.blocking_users
      assert r['data'].is_a?(Array)
    end

    def test_rotate_user_code
      r = MixinBot.api.rotate_user_code
      refute_nil r['data']['code_id']
    end

    def test_user_logs
      r = MixinBot.api.user_logs(limit: 10)
      assert r['data'].is_a?(Array)
    end
  end
end

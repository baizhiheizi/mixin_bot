# frozen_string_literal: true

module MixinApiStubs
  module Stubs
    # Users, profile, circles, apps, OAuth, sessions, and PIN routes.
    module UsersAndApps
      module_function

      def call(ctx)
        user_route(ctx) || circle_route(ctx) || app_route(ctx) || oauth_route(ctx)
      end

      def user_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]
        array = ctx[:array]

        if m == :get && path == '/me'
          return { 'data' => { 'user_id' => MixinBot.config.app_id, 'full_name' => 'Offline Bot', 'identity_number' => '0' },
                   'error' => nil }
        end
        if m == :get && path == '/safe/me'
          return { 'data' => { 'user_id' => MixinBot.config.app_id, 'full_name' => 'Offline Safe' }, 'error' => nil }
        end
        return { 'data' => [], 'error' => nil } if m == :get && %w[/friends /blocking_users /logs].include?(path)
        return { 'data' => { 'code_id' => SecureRandom.uuid }, 'error' => nil } if m == :get && path == '/me/code'
        if m == :post && path == '/me'
          return { 'data' => { 'full_name' => body['full_name'], 'user_id' => MixinBot.config.app_id }, 'error' => nil }
        end
        return { 'data' => true, 'error' => nil } if m == :post && path == '/me/preferences'
        return { 'data' => { 'user_id' => TEST_UID }, 'error' => nil } if m == :post && path == '/relationships'
        return { 'data' => { 'verified' => true }, 'error' => nil } if m == :post && path == '/pin/verify'
        return { 'data' => [], 'error' => nil } if m == :post && path == '/sessions/fetch'

        if m == :post && path == '/users'
          return {
            'data' => {
              'user_id' => SecureRandom.uuid,
              'session_id' => SecureRandom.uuid,
              'full_name' => body['full_name'],
              'pin_token_base64' => MixinBot::Support::Base64.urlsafe_encode64('aa' * 32, padding: false),
              'tip_counter' => 1
            },
            'error' => nil
          }
        end
        return { 'data' => [], 'error' => nil } if m == :get && path =~ %r{\A/users/[^/]+/apps/favorite\z}
        if m == :get && path.start_with?('/users/')
          return { 'data' => { 'user_id' => path.delete_prefix('/users/'), 'full_name' => 'User' }, 'error' => nil }
        end
        if m == :get && path.start_with?('/search/')
          return { 'data' => { 'user_id' => TEST_UID, 'identity_number' => TEST_MIXIN_ID }, 'error' => nil }
        end
        if m == :post && path == '/users/fetch'
          return { 'data' => (array || []).map { |uid| { 'user_id' => uid, 'full_name' => 'U' } }, 'error' => nil }
        end

        nil
      end

      def circle_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]

        return { 'data' => [], 'error' => nil } if m == :get && path == '/circles'
        if m == :get && path.start_with?('/circles/') && path.end_with?('/conversations')
          return { 'data' => [{ 'conversation_id' => SecureRandom.uuid, 'circle_id' => path.split('/')[2] }], 'error' => nil }
        end
        if m == :get && path.start_with?('/circles/') && !path.include?('/conversations')
          return { 'data' => { 'circle_id' => path.delete_prefix('/circles/'), 'name' => 'Test Circle' }, 'error' => nil }
        end
        if m == :post && path == '/circles'
          return { 'data' => { 'circle_id' => SecureRandom.uuid, 'name' => body['name'] }, 'error' => nil }
        end
        if m == :post && path =~ %r{\A/circles/[^/]+\z} && !path.end_with?('/delete')
          return { 'data' => { 'circle_id' => path.split('/')[2], 'name' => body['name'] }, 'error' => nil }
        end
        return { 'data' => true, 'error' => nil } if m == :post && path =~ %r{\A/circles/[^/]+/delete\z}
        if m == :post && (path =~ %r{\A/users/[^/]+/circles\z} || path =~ %r{\A/conversations/[^/]+/circles\z})
          return { 'data' => { 'circle_id' => body['circle_id'], 'action' => body['action'] }, 'error' => nil }
        end

        nil
      end

      def app_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]

        return { 'data' => [], 'error' => nil } if m == :get && path == '/apps'
        return { 'data' => AppBillingStubState.properties_payload, 'error' => nil } if m == :get && path == '/apps/property'
        if m == :get && path.start_with?('/apps/') && !path.include?('/favorite') && path != '/apps/property'
          return { 'data' => { 'app_id' => path.delete_prefix('/apps/'), 'name' => 'Test App' }, 'error' => nil }
        end
        if m == :get && path =~ %r{\A/safe/apps/[^/]+/billing\z}
          return { 'data' => AppBillingStubState.billing_payload(path.split('/')[3]), 'error' => nil }
        end
        return { 'data' => { 'app_id' => SecureRandom.uuid, 'name' => body['name'] }, 'error' => nil } if m == :post && path == '/apps'
        return { 'data' => { 'app_id' => body['app_id'] }, 'error' => nil } if m == :post && path == '/apps/favorite'
        return { 'data' => true, 'error' => nil } if m == :post && path == '/apps/unfavorite'
        return { 'data' => { 'app_id' => path.split('/')[2] }, 'error' => nil } if m == :post && path =~ %r{\A/apps/[^/]+/favorite\z}
        return { 'data' => true, 'error' => nil } if m == :post && path =~ %r{\A/apps/[^/]+/unfavorite\z}
        return { 'data' => { 'app_secret' => SecureRandom.uuid }, 'error' => nil } if m == :post && path =~ %r{\A/apps/[^/]+/secret\z}
        if m == :post && path =~ %r{\A/apps/[^/]+/security\z}
          return { 'data' => { 'app_id' => path.split('/')[2],
                               'allowed_ips' => body['allowed_ips'],
                               'resource_patterns' => body['resource_patterns'] }, 'error' => nil }
        end
        if m == :post && path =~ %r{\A/apps/[^/]+\z} && !path.end_with?('/favorite', '/unfavorite', '/secret', '/transfer')
          return { 'data' => { 'app_id' => path.split('/')[2], 'name' => body['name'] || 'Test App' }, 'error' => nil }
        end
        if m == :post && path =~ %r{\A/safe/apps/[^/]+/session\z}
          return { 'data' => { 'session_id' => SecureRandom.uuid, 'server_public_key' => 'aa' * 32 }, 'error' => nil }
        end
        if m == :post && path =~ %r{\A/safe/apps/[^/]+/register\z}
          return { 'data' => { 'spend_public_key' => body['spend_public_key'] }, 'error' => nil }
        end

        nil
      end

      def oauth_route(ctx)
        m = ctx[:method]
        path = ctx[:path]

        return { 'data' => { 'app_id' => MixinBot.config.app_id }, 'error' => nil } if m == :get && path == '/authorizations'
        if m == :post && path == '/oauth/authorize'
          return { 'data' => { 'authorization_id' => SecureRandom.uuid, 'code' => 'test-code' }, 'error' => nil }
        end
        return { 'data' => { 'access_token' => 'at', 'refresh_token' => 'rt' }, 'error' => nil } if m == :post && path == '/oauth/token'
        return { 'data' => true, 'error' => nil } if m == :post && path == '/oauth/cancel'

        nil
      end
    end
  end
end

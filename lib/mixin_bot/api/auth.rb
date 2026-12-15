# frozen_string_literal: true

module MixinBot
  class API
    module Auth
      def sign_oauth_access_token(method:, uri:, body:, scope:, authorization_id: nil, request_id: nil, **kwargs)
        authorization_id ||= kwargs[:_authorization_id]
        raise ArgumentError, 'authorization_id is required' if authorization_id.blank?

        MixinBot.utils.oauth_access_token(
          method,
          uri,
          body,
          exp_in: kwargs[:exp_in] || 300,
          scp: scope,
          app_id: kwargs[:app_id] || config.app_id,
          authorization_id:,
          private_key: kwargs[:private_key] || config.session_private_key,
          request_id:
        )
      end

      def oauth_token(code, code_verifier: nil)
        path = '/oauth/token'
        payload = {
          client_id: config.app_id,
          client_secret: config.client_secret,
          code:
        }
        payload[:code_verifier] = code_verifier if code_verifier.present?
        client.post path, **payload
      end

      def request_oauth(scope = nil)
        scope ||= 'PROFILE:READ'
        format(
          'https://mixin.one/oauth/authorize?client_id=%<app_id>s&scope=%<scope>s',
          app_id: config.app_id,
          scope:
        )
      end

      def authorize_code(**kwargs)
        scope = kwargs[:scope] || ['PROFILE:READ']
        scope = scope.split if scope.is_a?(String)

        data = authorization_data(
          kwargs[:app_id],
          scope,
          kwargs[:code_verifier]
        )

        path = '/oauth/authorize'
        pin = kwargs[:pin] || config.pin
        raise ArgumentError, 'pin is required' if pin.blank?

        tip = tip_or_legacy_pin_payload(pin, 'TIP:OAUTH:APPROVE:', data['scopes'], data['authorization_id'])
        payload = {
          authorization_id: data['authorization_id'],
          scopes: data['scopes'],
          pin_base64: tip[:pin_base64] || tip[:pin]
        }

        client.post path, **payload, access_token: kwargs[:access_token]
      end

      def authorizations(app_id: nil, access_token: nil)
        params = {}
        params[:app] = app_id if app_id
        client.get '/authorizations', **params, access_token:
      end

      def revoke_authorization(client_id, access_token: nil)
        client.post '/oauth/cancel', client_id:, access_token:
      end
      alias revoke_authorize revoke_authorization

      # REFRESH_OAUTH_CODE params for the OAuth authorization handshake.
      def oauth_code_params(app_id:, scope:, authorization_id: '', code_verifier: nil)
        {
          client_id: app_id,
          scope:,
          authorization_id:,
          code_challenge: code_verifier ? MixinBot.utils.oauth_code_challenge(code_verifier) : ''
        }
      end

      def authorization_data(app_id, scope = ['PROFILE:READ'], code_verifier = nil)
        @_code_params = oauth_code_params(app_id:, scope: Array(scope).join, code_verifier:)
        EM.run do
          start_blaze_connect do
            def on_open(websocket, _event) # rubocop:disable Lint/NestedMethodDefinition
              websocket.send write_ws_message(action: 'REFRESH_OAUTH_CODE', params: @_code_params)
            end

            def on_message(websocket, event) # rubocop:disable Lint/NestedMethodDefinition
              raw = JSON.parse ws_message(event.data)
              @_data = raw
              websocket.close
            end

            def on_close(_websocket, _event) # rubocop:disable Lint/NestedMethodDefinition
              EM.stop_event_loop
            end
          end
        end

        raise MixinBot::RequestError, @_data if @_data['error'].present?

        @_data['data']
      end
    end
  end
end

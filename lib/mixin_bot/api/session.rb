# frozen_string_literal: true

module MixinBot
  class API
    module Session
      def fetch_user_sessions(user_ids, access_token: nil, exp_in: 300, scp: 'FULL')
        raise ArgumentError, 'user_ids required' if Support.blank?(user_ids)

        client.fetch_post_array '/sessions/fetch', Array(user_ids), access_token:, exp_in:, scp:
      end
      alias fetch_user_session fetch_user_sessions
    end
  end
end

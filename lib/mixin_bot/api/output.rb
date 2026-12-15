# frozen_string_literal: true

module MixinBot
  class API
    module Output
      def build_threshold_script(threshold)
        s = threshold.to_s(16)
        s = "0#{s}" if s.length == 1
        raise 'NVALID THRESHOLD' if s.length > 2

        "fffe#{s}"
      end

      def safe_outputs(**kwargs)
        asset = kwargs[:asset] || kwargs[:asset_id]
        limit = kwargs[:limit] || 250
        offset = kwargs[:offset]
        state = kwargs[:state]
        access_token = kwargs[:access_token]
        members = kwargs[:members].presence || [config.app_id]
        threshold = kwargs[:threshold] || members.length

        members_hash = MixinBot.utils.hash_members(members)

        path = '/safe/outputs'
        params = {
          members: members_hash,
          threshold:,
          limit:
        }
        params[:offset] = offset if offset.present? && offset.to_i.positive?
        params[:asset] = asset if asset.present?
        params[:state] = state if state.present?
        params[:order] = kwargs[:order] if kwargs[:order].present?

        client.get path, **params.compact, access_token:
      end
      alias outputs safe_outputs

      def safe_output(id, access_token: nil)
        path = format('/safe/outputs/%<id>s', id:)
        client.get path, access_token:
      end
      alias output safe_output
    end
  end
end

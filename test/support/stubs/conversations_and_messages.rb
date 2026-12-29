# frozen_string_literal: true

module MixinApiStubs
  module Stubs
    # Conversations, participants, messages, encrypted messages, acks, and attachments.
    module ConversationsAndMessages
      module_function

      def call(ctx)
        message_route(ctx) || attachment_route(ctx) || conversation_route(ctx)
      end

      def message_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]
        array = ctx[:array]

        return { 'data' => true, 'error' => nil } if m == :post && path == '/acknowledgements'
        return { 'data' => { 'state' => 'SUCCESS' }, 'error' => nil } if m == :post && path == '/encrypted_messages'

        if m == :post && path == '/messages'
          src = array&.first || body
          src = {} unless src.is_a?(Hash)
          return { 'data' => { 'message_id' => src['message_id'] || SecureRandom.uuid }, 'error' => nil }
        end

        nil
      end

      def attachment_route(ctx)
        m = ctx[:method]
        path = ctx[:path]

        if m == :get && path =~ %r{\A/attachments/[^/]+\z}
          return { 'data' => { 'attachment_id' => path.split('/').last, 'mime_type' => 'image/png' }, 'error' => nil }
        end
        if m == :post && path == '/attachments'
          return {
            'data' => {
              'type' => 'attachment',
              'attachment_id' => SecureRandom.uuid,
              'upload_url' => 'https://offline-upload.test/put',
              'view_url' => 'https://offline-upload.test/view'
            },
            'error' => nil
          }
        end

        nil
      end

      def conversation_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]

        return create_conversation(ctx) if m == :post && path == '/conversations'
        if m == :post && path =~ %r{/conversations/[^/]+/(mute|disappear)\z}
          return { 'data' => { 'duration' => body['duration'] }, 'error' => nil }
        end
        if m == :get && path.start_with?('/conversations/') && !path.delete_prefix('/conversations/').include?('/')
          return show_conversation(path.delete_prefix('/conversations/'))
        end
        return update_conversation(path.split('/')[2], body) if m == :post && path =~ %r{\A/conversations/[^/]+\z}
        if m == :post && path =~ %r{/conversations/[^/]+/rotate\z}
          return snapshot_group(ConversationStubState.touch_rotate!(path.split('/')[2]))
        end
        return participant_route(ctx) if m == :post && path =~ %r{/conversations/[^/]+/participants/}
        return { 'data' => nil, 'error' => nil } if m == :post && path =~ %r{/conversations/[^/]+/(exit|join)\z}

        nil
      end

      def create_conversation(ctx)
        body = ctx[:body]
        cid = body['conversation_id']
        if body['category'] == 'GROUP'
          g = ConversationStubState.group(cid)
          g['name'] = body['name'].to_s
          g['announcement'] = body['announcement'].to_s
          g['participants'] = (body['participants'] || []).map do |p|
            (p.is_a?(Hash) ? MixinBot::Support.stringify_keys(p) : {}).merge('role' => '')
          end
          return snapshot_group(g)
        end

        rid = body.dig('participants', 0, 'user_id') || TEST_UID
        {
          'data' => {
            'conversation_id' => cid,
            'participant_sessions' => [{ 'user_id' => rid, 'session_id' => SecureRandom.uuid, 'public_key' => ctx[:stub_pk] }]
          },
          'error' => nil
        }
      end

      def show_conversation(cid)
        g = ConversationStubState.group(cid)
        return snapshot_group(g) if MixinBot::Support.present?(g['name']) || g['participants'].any?

        { 'data' => { 'conversation_id' => cid, 'code_id' => SecureRandom.uuid, 'participants' => [],
                      'name' => '', 'announcement' => '' }, 'error' => nil }
      end

      def update_conversation(cid, body)
        g = ConversationStubState.group(cid)
        g['name'] = body['name'] if body['name']
        g['announcement'] = body['announcement'] if body['announcement']
        snapshot_group(g)
      end

      def participant_route(ctx)
        path = ctx[:path]
        items = ctx[:array] || (ctx[:body].is_a?(Array) ? ctx[:body] : [])
        g = ConversationStubState.group(path.split('/')[2])

        case path
        when %r{/participants/ROLE\z}
          apply_roles(g, items)
        when %r{/participants/REMOVE\z}
          uids = items.map { |x| x['user_id'] }
          g['participants'].reject! { |x| uids.include?(x['user_id']) }
        when %r{/participants/ADD\z}
          items.each do |p|
            ph = p.is_a?(Hash) ? MixinBot::Support.stringify_keys(p) : {}
            g['participants'] << ph.merge('role' => '') unless g['participants'].any? { |x| x['user_id'] == ph['user_id'] }
          end
        else
          return nil
        end

        snapshot_group(g)
      end

      def apply_roles(group, items)
        items.each do |p|
          entry = group['participants'].find { |x| x['user_id'] == p['user_id'] }
          if entry
            entry['role'] = p['role']
          else
            group['participants'] << (p.is_a?(Hash) ? MixinBot::Support.stringify_keys(p) : {})
          end
        end
      end

      def snapshot_group(group)
        { 'data' => JSON.parse(JSON.generate(group)), 'error' => nil }
      end
    end
  end
end

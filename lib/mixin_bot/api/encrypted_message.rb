# frozen_string_literal: true

module MixinBot
  class API
    module EncryptedMessage
      ENCRYPTED_CATEGORIES = {
        text: 'ENCRYPTED_TEXT',
        post: 'ENCRYPTED_POST',
        image: 'ENCRYPTED_IMAGE',
        data: 'ENCRYPTED_DATA',
        sticker: 'ENCRYPTED_STICKER',
        contact: 'ENCRYPTED_CONTACT',
        audio: 'ENCRYPTED_AUDIO',
        video: 'ENCRYPTED_VIDEO'
      }.freeze

      SESSION_SLOT_SIZE = MixinBot::EncryptedMessage::Cipher::SESSION_SLOT_SIZE
      MESSAGE_HEADER_SIZE = MixinBot::EncryptedMessage::Cipher::MESSAGE_HEADER_SIZE
      MESSAGE_NONCE_SIZE = MixinBot::EncryptedMessage::Cipher::MESSAGE_NONCE_SIZE
      MESSAGE_TAG_SIZE = MixinBot::EncryptedMessage::Cipher::MESSAGE_TAG_SIZE
      WRAPPED_KEY_PADDING = MixinBot::EncryptedMessage::Cipher::WRAPPED_KEY_PADDING

      ENCRYPTED_CATEGORIES.each do |kind, category|
        define_method("encrypted_#{kind}") do |options|
          base_encrypted_message_params(options.merge(category:))
        end

        define_method("send_encrypted_#{kind}_message") do |options|
          send_encrypted_message(public_send("encrypted_#{kind}", options))
        end
      end

      def base_encrypted_message_params(options)
        MixinBot::EncryptedMessage::Cipher.build_message_params(options, prepare_recipient(options[:sessions]))
      end

      def send_encrypted_messages(messages)
        send_encrypted_message(messages)
      end

      def send_encrypted_message(payload)
        payload = [payload] if payload.is_a?(Hash)
        raise ArgumentError, 'Wrong payload format!' unless payload.is_a?(Array)

        client.post '/encrypted_messages', *payload
      end

      def post_encrypted_messages(messages = nil, session_store: nil, **kwargs)
        messages = kwargs.delete(:messages) if messages.nil? && kwargs.key?(:messages)
        messages = [messages] unless messages.is_a?(Array)
        raise ArgumentError, 'messages must not be empty' if messages.empty?

        unknown = kwargs.keys - %i[access_token exp_in scp]
        raise ArgumentError, "unsupported options: #{unknown.join(', ')}" if unknown.any?

        original = normalize_encrypted_batch(messages)
        dispatch_encrypted_batch(original, session_store || (@session_store ||= MixinBot::SessionStore.new), **kwargs)
      end

      def cached_encrypted_sessions(store, recipient_id)
        MixinBot::EncryptedMessage::Cipher.cached_sessions(store, recipient_id)
      end

      def fetch_encrypted_message_sessions!(recipient_ids, store, **)
        MixinBot::EncryptedMessage::Cipher.fetch_sessions!(self, recipient_ids, store, **)
      end

      def encrypted_message_request(message, sessions)
        base_encrypted_message_params(message.merge(sessions:, silent: (message[:silent] ? true : false)))
      end

      def encrypted_message_results(messages, responses)
        MixinBot::EncryptedMessage::Cipher.results_and_failures(messages, responses)
      end

      def encrypt_message(data, sessions = [], sk: nil, pk: nil) # rubocop:disable Naming/MethodParameterName
        MixinBot::EncryptedMessage::Cipher.encrypt_message(config, data, sessions, sk:, pk:)
      end

      def decrypt_message(data, sk: nil, si: nil) # rubocop:disable Naming/MethodParameterName
        MixinBot::EncryptedMessage::Cipher.decrypt_message(config, data, sk:, si:)
      end

      private

      def prepare_recipient(sessions, sender: nil)
        MixinBot::EncryptedMessage::Cipher.prepare_recipient(config, sessions, sender:)
      end

      def normalize_encrypted_batch(messages)
        seen_ids = Set.new
        messages.map do |options|
          message = options.to_h.transform_keys(&:to_sym)
          raise ArgumentError, 'recipient_id is required' if Support.blank?(message[:recipient_id])

          message[:message_id] ||= SecureRandom.uuid
          raise ArgumentError, "duplicate message_id #{message[:message_id]}" unless seen_ids.add?(message[:message_id])

          message
        end
      end

      def dispatch_encrypted_batch(original, store, **)
        pending = original
        final_results = {}
        responses = nil

        2.times do |attempt|
          sessions_by_id = resolve_batch_sessions(pending, store, **)
          requests = MixinBot::EncryptedMessage::Cipher.batch_requests(config, pending, sessions_by_id)
          responses = client.post('/encrypted_messages', *requests, **)
          data = responses['data'].is_a?(Hash) ? [responses['data']] : responses['data']
          raise ArgumentError, 'unexpected /encrypted_messages response format' unless data.is_a?(Array)

          results, failures = encrypted_message_results(pending, data)
          final_results.merge!(results)
          break if failures.empty? || attempt.positive?

          pending = failures
          pending.map { |message| message[:recipient_id] }.uniq.each { |recipient_id| store.store(recipient_id, nil) }
        end

        responses.to_h['data'] = original.filter_map { |message| final_results[message[:message_id]] }
        responses
      end

      def resolve_batch_sessions(pending, store, **)
        recipient_ids = pending.map { |message| message[:recipient_id] }.uniq
        sessions_by_id = recipient_ids.to_h { |id| [id, cached_encrypted_sessions(store, id)] }
        missing = recipient_ids.reject { |id| sessions_by_id[id] }
        sessions_by_id.merge!(fetch_encrypted_message_sessions!(missing, store, **)) if missing.any?
        sessions_by_id
      end
    end
  end
end

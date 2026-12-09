# frozen_string_literal: false

module MixinBot
  class API
    module EncryptedMessage
      def encrypted_text(options)
        options.merge!(category: 'ENCRYPTED_TEXT')
        base_encrypted_message_params(options)
      end

      def encrypted_post(options)
        options.merge!(category: 'ENCRYPTED_POST')
        base_encrypted_message_params(options)
      end

      def encrypted_image(options)
        options.merge!(category: 'ENCRYPTED_IMAGE')
        base_encrypted_message_params(options)
      end

      def encrypted_data(options)
        options.merge!(category: 'ENCRYPTED_DATA')
        base_encrypted_message_params(options)
      end

      def encrypted_sticker(options)
        options.merge!(category: 'ENCRYPTED_STICKER')
        base_encrypted_message_params(options)
      end

      def encrypted_contact(options)
        options.merge!(category: 'ENCRYPTED_CONTACT')
        base_encrypted_message_params(options)
      end

      def encrypted_audio(options)
        options.merge!(category: 'ENCRYPTED_AUDIO')
        base_encrypted_message_params(options)
      end

      def encrypted_video(options)
        options.merge!(category: 'ENCRYPTED_VIDEO')
        base_encrypted_message_params(options)
      end

      # use HTTP to send message
      def send_encrypted_text_message(options)
        send_encrypted_message encrypted_text(options)
      end

      def send_encrypted_post_message(options)
        send_encrypted_message encrypted_post(options)
      end

      def send_encrypted_image_message(options)
        send_encrypted_message encrypted_image(options)
      end

      def send_encrypted_data_message(options)
        send_encrypted_message encrypted_data(options)
      end

      def send_encrypted_sticker_message(options)
        send_encrypted_message encrypted_sticker(options)
      end

      def send_encrypted_contact_message(options)
        send_encrypted_message encrypted_contact(options)
      end

      def send_encrypted_audio_message(options)
        send_encrypted_message encrypted_audio(options)
      end

      def send_encrypted_video_message(options)
        send_encrypted_message encrypted_video(options)
      end

      # base format of message params
      def base_encrypted_message_params(options)
        data = options[:data].is_a?(String) ? options[:data] : options[:data].to_json
        data_base64 = encrypt_message Base64.urlsafe_encode64(data, padding: false), options[:sessions]
        session_ids = options[:sessions].map { |s| s['session_id'] || s[:session_id] }.compact.sort
        checksum = MixinBot.utils.generate_user_checksum(options[:sessions])

        {
          conversation_id: options[:conversation_id],
          recipient_id: options[:recipient_id],
          representative_id: options[:representative_id],
          category: options[:category],
          quote_message_id: options[:quote_message_id],
          message_id: options[:message_id] || SecureRandom.uuid,
          data_base64:,
          checksum:,
          recipient_sessions: session_ids.map { |session_id| { session_id: } },
          # Go's MessageRequest always serializes `silent`; default stays false
          silent: (options[:silent] ? true : false)
        }.compact
      end

      def send_encrypted_messages(messages)
        send_encrypted_message messages
      end

      # http post request
      def send_encrypted_message(payload)
        path = '/encrypted_messages'
        payload = [payload] if payload.is_a? Hash
        raise ArgumentError, 'Wrong payload format!' unless payload.is_a? Array

        client.post path, *payload
      end

      ##
      # Encrypt and send messages using each recipient's current sessions.
      #
      # Accepts a single options hash or an array of them (same shapes as
      # +send_encrypted_*_message+). Sessions are resolved through the session
      # store - +session_store:+, or the per-API-instance default store - and
      # fetched via +POST /sessions/fetch+ on a cache miss. Messages the server
      # rejects because a recipient's sessions changed have their sessions
      # evicted, refreshed, and are retried once. The returned envelope carries
      # every message's final +state+ (SUCCESS/FAILED).
      #
      # @param messages [Hash, Array<Hash>] unencrypted message options
      # @param session_store [#fetch, #store] session cache; +store(id, nil)+ evicts
      # @return [MixinBot::Models::ApiEnvelope] per-message responses (+state+ SUCCESS/FAILED)
      #
      def post_encrypted_messages(messages = nil, session_store: nil, **kwargs)
        messages = kwargs.delete(:messages) if messages.nil? && kwargs.key?(:messages)
        messages = [messages] unless messages.is_a? Array
        raise ArgumentError, 'messages must not be empty' if messages.empty?

        token_keys = %i[access_token exp_in scp]
        unknown = kwargs.keys - token_keys
        raise ArgumentError, "unsupported options: #{unknown.join(', ')}" if unknown.any?

        original = messages.map { |message| message.to_h.transform_keys(&:to_sym) }
        seen_ids = []
        pending = original.map do |message|
          raise ArgumentError, 'recipient_id is required' if message[:recipient_id].blank?
          if message[:message_id] && seen_ids.include?(message[:message_id])
            raise ArgumentError,
                  "duplicate message_id #{message[:message_id]}"
          end

          message[:message_id] ||= SecureRandom.uuid
          seen_ids << message[:message_id]
          message
        end

        store = session_store || (@session_store ||= MixinBot::SessionStore.new)
        final_results = {}
        responses = nil

        2.times do |attempt|
          recipient_ids = pending.map { |message| message[:recipient_id] }.uniq
          missing = recipient_ids.reject { |recipient_id| cached_encrypted_sessions(store, recipient_id).present? }
          fetched = missing.any? ? fetch_encrypted_message_sessions!(missing, store, **kwargs) : {}

          requests = pending.map do |message|
            sessions = cached_encrypted_sessions(store, message[:recipient_id]) || fetched[message[:recipient_id]]
            raise ArgumentError, "no sessions found for recipient #{message[:recipient_id]}" if sessions.blank?

            encrypted_message_request(message, sessions)
          end
          responses = client.post '/encrypted_messages', *requests, **kwargs

          data = responses['data']
          data = [data] if data.is_a?(Hash)
          raise ArgumentError, 'unexpected /encrypted_messages response format' unless data.is_a? Array

          results, failures = encrypted_message_results(pending, data)
          final_results.merge!(results)
          break if failures.empty? || attempt.positive?

          pending = failures
          # the FAILED recipients' sessions are assumed expired: evict + refresh
          pending.map { |message| message[:recipient_id] }.uniq.each { |recipient_id| store.store recipient_id, nil }
        end

        responses.to_h['data'] = original.filter_map { |message| final_results[message[:message_id]] }
        responses
      end

      # Read a recipient's sessions from the store. Stores that raise (a Redis
      # outage) or return non-list values count as a cache miss, mirroring the
      # Go SDK's `if sessions, err := store.Get(...); err == nil` tolerance.
      def cached_encrypted_sessions(store, recipient_id)
        cached = begin
          # block form keeps 1-arity duck-typed stores (Hash included) working
          store.fetch(recipient_id) { nil } # rubocop:disable Style/RedundantFetchBlock
        rescue StandardError
          nil
        end

        sessions = Array(cached)
        return nil unless sessions.all?(Hash)
        return nil if sessions.empty?

        sessions.map(&:stringify_keys)
      end

      # Fetch sessions for the given recipients and write them to the store.
      # Returns { recipient_id => sessions } for the resolved recipients.
      def fetch_encrypted_message_sessions!(recipient_ids, store, **kwargs)
        return {} if recipient_ids.empty?

        response = fetch_user_sessions(recipient_ids, **kwargs.slice(:access_token, :exp_in, :scp))
        grouped = {}
        Array(response['data']).each do |session|
          owner = session['user_id'].presence
          owner = recipient_ids.first if owner.blank? && recipient_ids.one?
          grouped[owner] = (grouped[owner] || []) + [session] if owner.present?
        end

        recipient_ids.each_with_object({}) do |recipient_id, resolved|
          sessions = grouped[recipient_id]
          raise ArgumentError, "no sessions found for recipient #{recipient_id}" if sessions.blank?

          store.store recipient_id, sessions.map(&:stringify_keys)
          resolved[recipient_id] = sessions.map(&:stringify_keys)
        end
      end

      def encrypted_message_request(message, sessions)
        base_encrypted_message_params message.merge(sessions:, silent: (message[:silent] ? true : false))
      end

      # Maps each pending message to its server response. Returns
      # [results_by_message_id, failed_messages]; raises on malformed responses.
      def encrypted_message_results(messages, responses)
        by_message_id = responses.to_h { |response| [response['message_id'], response] }

        results = {}
        failures = []
        messages.each do |message|
          response = by_message_id[message[:message_id]]
          raise ArgumentError, "encrypted message response missing for #{message[:message_id]}" if response.nil?

          results[message[:message_id]] = response
          case response['state']
          when 'SUCCESS' then nil
          when 'FAILED' then failures << message
          else raise ArgumentError, "encrypted message #{message[:message_id]} returned unknown state #{response['state']}"
          end
        end
        [results, failures]
      end

      SESSION_SLOT_SIZE = 64
      MESSAGE_HEADER_SIZE = 35
      MESSAGE_NONCE_SIZE = 12
      MESSAGE_TAG_SIZE = 16
      WRAPPED_KEY_PADDING = ("\x10".b * 16).freeze

      # Builds the payload in one binary String buffer:
      # version 1, the session count as a little-endian uint16, the sender's
      # Curve25519 public key, one (session id, iv, encrypted key) triple per
      # session, then the GCM nonce, ciphertext and tag. Returns it base64url-encoded.
      def encrypt_message(data, sessions = [], sk: nil, pk: nil) # rubocop:disable Naming/MethodParameterName
        unless sessions.is_a?(Array) && sessions.size.between?(1, 65_535) &&
               sessions.all? { |session| session.is_a?(Hash) && session.key?('session_id') && session.key?('public_key') }
          raise ArgumentError, 'invalid encrypted message recipient sessions'
        end

        sk ||= config.session_private_key[0...32]
        pk ||= config.session_private_key[32...]

        encrypter = OpenSSL::Cipher.new('AES-128-GCM').encrypt
        key = encrypter.random_key
        nounce = encrypter.random_iv
        encrypter.key = key
        encrypter.iv = nounce
        encrypter.auth_data = ''
        ciphertext = encrypter.update(Base64.urlsafe_decode64(data)) + encrypter.final + encrypter.auth_tag

        bytes = [1, sessions.size].pack('Cv')
        bytes << MixinBot.utils.ed25519_pk_to_curve25519(pk)
        curve_secret = JOSE::JWA::Ed25519.secret_to_curve25519(sk)
        wrapped_key = key + WRAPPED_KEY_PADDING

        sessions.each do |session|
          session_key = Base64.urlsafe_decode64(session['public_key'])
          aes_key = MixinBot.utils.message_shared_key(curve_secret, session_key)

          encrypter = OpenSSL::Cipher.new('AES-256-CBC').encrypt
          encrypter.padding = 0
          encrypter.key = aes_key
          iv = encrypter.random_iv
          encrypter.iv = iv

          bytes << packed_message_session(session['session_id'])
          bytes << iv
          bytes << encrypter.update(wrapped_key) << encrypter.final
        end

        bytes << nounce
        bytes << ciphertext

        Base64.urlsafe_encode64 bytes, padding: false
      end

      # Validates the framing before unwrapping the session key. The
      # plaintext stays in the historically returned padded base64 format.
      #
      # @param data [String] base64url-encoded encrypted message
      # @param sk [String] session private key seed (defaults to the configured one)
      # @param si [String] session id the message must be addressed to (defaults to the configured one)
      # @return [String] plaintext, padded base64url-encoded as it historically was
      # @raise [MixinBot::DecryptionError] if the payload is malformed, is not
      #   addressed to +si+, or its ciphertext fails authentication
      # @raise [MixinBot::ArgumentError] if +si+ is not a UUID
      #
      def decrypt_message(data, sk: nil, si: nil) # rubocop:disable Naming/MethodParameterName
        begin
          bytes = Base64.urlsafe_decode64 data
        rescue ::ArgumentError => e
          raise DecryptionError, e.message
        end

        si ||= config.session_id
        sk ||= config.session_private_key[0...32]

        raise DecryptionError, 'invalid encrypted message header' if bytes.bytesize < MESSAGE_HEADER_SIZE || bytes.getbyte(0) != 1

        session_length = bytes.unpack1('v', offset: 1)
        prefix_size = MESSAGE_HEADER_SIZE + (session_length * SESSION_SLOT_SIZE)
        if session_length.zero? || bytes.bytesize < prefix_size + MESSAGE_NONCE_SIZE + MESSAGE_TAG_SIZE
          raise DecryptionError, 'invalid encrypted message session count or length'
        end

        session = packed_message_session(si)
        offset = MESSAGE_HEADER_SIZE.step(prefix_size - SESSION_SLOT_SIZE, SESSION_SLOT_SIZE).find do |position|
          bytes.byteslice(position, 16) == session
        end
        raise DecryptionError, 'encrypted message recipient not found' unless offset

        decrypt_message_payload(bytes, offset, prefix_size, sk)
      end

      private

      def packed_message_session(session_id)
        unless session_id.is_a?(String) && session_id.match?(/\A(?:\h{32}|\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/)
          raise ArgumentError, 'invalid encrypted message session ID'
        end

        MixinBot::UUID.new(hex: session_id).packed
      end

      def decrypt_message_payload(bytes, offset, prefix_size, secret)
        decrypter = OpenSSL::Cipher.new('AES-256-CBC').decrypt
        decrypter.padding = 0
        decrypter.key = MixinBot.utils.message_shared_key(
          JOSE::JWA::Ed25519.secret_to_curve25519(secret), bytes.byteslice(3, 32)
        )
        decrypter.iv = bytes.byteslice(offset + 16, 16)
        wrapped_key = decrypter.update(bytes.byteslice(offset + 32, 32)) + decrypter.final
        padding_valid = OpenSSL.fixed_length_secure_compare(wrapped_key.byteslice(16, 16), WRAPPED_KEY_PADDING)

        decrypter = OpenSSL::Cipher.new('AES-128-GCM').decrypt
        decrypter.key = wrapped_key.byteslice(0, 16)
        decrypter.iv = bytes.byteslice(prefix_size, MESSAGE_NONCE_SIZE)
        decrypter.auth_tag = bytes.byteslice(-MESSAGE_TAG_SIZE, MESSAGE_TAG_SIZE)
        decrypter.auth_data = ''
        ciphertext = bytes[(prefix_size + MESSAGE_NONCE_SIZE)...-MESSAGE_TAG_SIZE]
        plaintext = decrypter.update(ciphertext) + decrypter.final
        raise DecryptionError, 'invalid encrypted message ciphertext' unless padding_valid

        Base64.urlsafe_encode64(plaintext)
      rescue OpenSSL::Cipher::CipherError, OpenSSL::BNError
        raise DecryptionError, 'invalid encrypted message ciphertext'
      rescue ::ArgumentError => e
        # e.g. a session secret JOSE refuses ('secret must be 32 bytes'): a
        # decryption failure for the caller, not a stdlib leak.
        raise DecryptionError, e.message
      end
    end
  end
end

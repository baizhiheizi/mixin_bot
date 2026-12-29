# frozen_string_literal: true

module MixinBot
  module EncryptedMessage
    # Pure AES-128-GCM / AES-256-CBC framing and session cache/refresh logic
    # for Mixin encrypted messages.
    module Cipher
      SESSION_SLOT_SIZE = 64
      MESSAGE_HEADER_SIZE = 35
      MESSAGE_NONCE_SIZE = 12
      MESSAGE_TAG_SIZE = 16
      WRAPPED_KEY_PADDING = ("\x10".b * 16).freeze

      module_function

      def encrypt_message(config, data, sessions = [], sk: nil, pk: nil) # rubocop:disable Naming/MethodParameterName
        keys = prepare_message_keys(config, sessions, seed: sk, public_key: pk)
        encrypt_message_bytes(Support::Base64.urlsafe_decode64(data), keys)
      end

      def decrypt_message(config, data, sk: nil, si: nil) # rubocop:disable Naming/MethodParameterName
        bytes = decode_ciphertext!(data)
        si ||= config.session_id
        sk ||= config.session_private_key[0...32]

        raise DecryptionError, 'invalid encrypted message header' if bytes.bytesize < MESSAGE_HEADER_SIZE || bytes.getbyte(0) != 1

        session_length = bytes.unpack1('v', offset: 1)
        prefix_size = MESSAGE_HEADER_SIZE + (session_length * SESSION_SLOT_SIZE)
        if session_length.zero? || bytes.bytesize < prefix_size + MESSAGE_NONCE_SIZE + MESSAGE_TAG_SIZE
          raise DecryptionError, 'invalid encrypted message session count or length'
        end

        session = packed_message_session(si)
        offset = find_session_offset(bytes, prefix_size, session)
        raise DecryptionError, 'encrypted message recipient not found' unless offset

        decrypt_message_payload(bytes, offset, prefix_size, sk)
      end

      def batch_requests(config, messages, sessions_by_id)
        sender = message_sender_keys(config)
        recipients = sessions_by_id.transform_values { |sessions| prepare_recipient(config, sessions, sender:) }
        messages.map { |message| build_message_params(message, recipients.fetch(message[:recipient_id])) }
      end

      def prepare_recipient(config, sessions, sender: nil)
        keys = prepare_message_keys(config, sessions, sender:)
        ids = sessions.map { |session| session['session_id'] }.sort
        { keys:, checksum: ::Digest::MD5.hexdigest(ids.join), sessions: ids.map { |session_id| { session_id: } } }
      end

      def build_message_params(options, recipient)
        data = options[:data].is_a?(String) ? options[:data] : options[:data].to_json
        {
          conversation_id: options[:conversation_id],
          recipient_id: options[:recipient_id],
          representative_id: options[:representative_id],
          category: options[:category],
          quote_message_id: options[:quote_message_id],
          message_id: options[:message_id] || SecureRandom.uuid,
          data_base64: encrypt_message_bytes(data, recipient[:keys]),
          checksum: recipient[:checksum],
          recipient_sessions: recipient[:sessions],
          silent: (options[:silent] ? true : false)
        }.compact
      end

      def message_sender_keys(config, seed = nil, public_key = nil)
        seed ||= config.session_private_key[0...32]
        public_key ||= config.session_private_key[32...]
        [MixinBot.utils.ed25519_secret_to_curve25519(seed), MixinBot.utils.ed25519_pk_to_curve25519(public_key)]
      end

      def prepare_message_keys(config, sessions, sender: nil, seed: nil, public_key: nil)
        unless sessions.is_a?(Array) && sessions.size.between?(1, 65_535) &&
               sessions.all? { |session| session.is_a?(Hash) && session.key?('session_id') && session.key?('public_key') }
          raise ArgumentError, 'invalid encrypted message recipient sessions'
        end

        curve_secret, curve_public = sender || message_sender_keys(config, seed, public_key)
        header = [1, sessions.size].pack('Cv') << curve_public
        slots = sessions.map do |session|
          session_key = Support::Base64.urlsafe_decode64(session['public_key'])
          [packed_message_session(session['session_id']), MixinBot.utils.message_shared_key(curve_secret, session_key)]
        end
        [header, slots]
      end

      def encrypt_message_bytes(data, keys)
        header, slots = keys
        encrypter = OpenSSL::Cipher.new('AES-128-GCM').encrypt
        key = encrypter.random_key
        nonce = encrypter.random_iv
        encrypter.key = key
        encrypter.iv = nonce
        encrypter.auth_data = ''

        bytes = header.dup
        wrapped_key = key + WRAPPED_KEY_PADDING
        slots.each { |session_id, aes_key| append_wrapped_slot(bytes, session_id, aes_key, wrapped_key) }
        bytes << nonce << encrypter.update(data) << encrypter.final << encrypter.auth_tag
        Support::Base64.urlsafe_encode64(bytes, padding: false)
      end

      def cached_sessions(store, recipient_id)
        cached = begin
          store.fetch(recipient_id) { nil } # rubocop:disable Style/RedundantFetchBlock
        rescue StandardError
          nil
        end

        sessions = Array(cached)
        return nil unless sessions.all?(Hash) && sessions.any?

        sessions.map { |session| Support.stringify_keys(session) }
      end

      def fetch_sessions!(api, recipient_ids, store, **kwargs)
        return {} if recipient_ids.empty?

        response = api.fetch_user_sessions(recipient_ids, **kwargs.slice(:access_token, :exp_in, :scp))
        grouped = group_sessions_by_owner(response['data'], recipient_ids)
        store_sessions_by_recipient(recipient_ids, grouped, store)
      end

      def results_and_failures(messages, responses)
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

      def decode_ciphertext!(data)
        Support::Base64.urlsafe_decode64(data)
      rescue ::ArgumentError => e
        raise DecryptionError, e.message
      end

      def find_session_offset(bytes, prefix_size, session)
        MESSAGE_HEADER_SIZE.step(prefix_size - SESSION_SLOT_SIZE, SESSION_SLOT_SIZE).find do |position|
          bytes.byteslice(position, 16) == session
        end
      end

      def append_wrapped_slot(bytes, session_id, aes_key, wrapped_key)
        wrapper = OpenSSL::Cipher.new('AES-256-CBC').encrypt
        wrapper.padding = 0
        wrapper.key = aes_key
        iv = wrapper.random_iv
        wrapper.iv = iv
        bytes << session_id << iv << wrapper.update(wrapped_key) << wrapper.final
      end

      def packed_message_session(session_id)
        unless session_id.is_a?(String) && session_id.match?(/\A(?:\h{32}|\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/)
          raise ArgumentError, 'invalid encrypted message session ID'
        end

        MixinBot::UUID.new(hex: session_id).packed
      end

      def decrypt_message_payload(bytes, offset, prefix_size, secret)
        wrapped_key = unwrap_message_key(bytes, offset, secret)
        padding_valid = OpenSSL.fixed_length_secure_compare(wrapped_key.byteslice(16, 16), WRAPPED_KEY_PADDING)
        plaintext = decrypt_gcm_payload(bytes, prefix_size, wrapped_key.byteslice(0, 16))
        raise DecryptionError, 'invalid encrypted message ciphertext' unless padding_valid

        Support::Base64.urlsafe_encode64(plaintext)
      rescue OpenSSL::Cipher::CipherError, OpenSSL::BNError
        raise DecryptionError, 'invalid encrypted message ciphertext'
      rescue ::ArgumentError => e
        raise DecryptionError, e.message
      end

      def unwrap_message_key(bytes, offset, secret)
        decrypter = OpenSSL::Cipher.new('AES-256-CBC').decrypt
        decrypter.padding = 0
        decrypter.key = MixinBot.utils.message_shared_key(
          MixinBot.utils.ed25519_secret_to_curve25519(secret), bytes.byteslice(3, 32)
        )
        decrypter.iv = bytes.byteslice(offset + 16, 16)
        decrypter.update(bytes.byteslice(offset + 32, 32)) + decrypter.final
      end

      def decrypt_gcm_payload(bytes, prefix_size, key)
        decrypter = OpenSSL::Cipher.new('AES-128-GCM').decrypt
        decrypter.key = key
        decrypter.iv = bytes.byteslice(prefix_size, MESSAGE_NONCE_SIZE)
        decrypter.auth_tag = bytes.byteslice(-MESSAGE_TAG_SIZE, MESSAGE_TAG_SIZE)
        decrypter.auth_data = ''
        ciphertext = bytes[(prefix_size + MESSAGE_NONCE_SIZE)...-MESSAGE_TAG_SIZE]
        decrypter.update(ciphertext) + decrypter.final
      end

      def group_sessions_by_owner(raw_sessions, recipient_ids)
        grouped = {}
        Array(raw_sessions).each do |session|
          owner = Support.presence(session['user_id'])
          owner = recipient_ids.first if Support.blank?(owner) && recipient_ids.one?
          (grouped[owner] ||= []) << session if Support.present?(owner)
        end
        grouped
      end

      def store_sessions_by_recipient(recipient_ids, grouped, store)
        recipient_ids.each_with_object({}) do |recipient_id, resolved|
          sessions = grouped[recipient_id]
          raise ArgumentError, "no sessions found for recipient #{recipient_id}" if Support.blank?(sessions)

          normalized = sessions.map { |session| Support.stringify_keys(session) }
          store.store(recipient_id, normalized)
          resolved[recipient_id] = normalized
        end
      end
    end
  end
end

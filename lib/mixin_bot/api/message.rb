# frozen_string_literal: true

module MixinBot
  class API
    # https://developers.mixin.one/api/beta-mixin-message/websocket-messages/
    module Message
      def list_pending_message
        write_ws_message(action: 'LIST_PENDING_MESSAGES', params: {})
      end

      def acknowledge_message_receipt(message_id)
        params = {
          message_id:,
          status: 'READ'
        }
        write_ws_message(action: 'ACKNOWLEDGE_MESSAGE_RECEIPT', params:)
      end

      MESSAGE_CATEGORIES = {
        plain_text: 'PLAIN_TEXT',
        plain_post: 'PLAIN_POST',
        plain_image: 'PLAIN_IMAGE',
        plain_data: 'PLAIN_DATA',
        plain_sticker: 'PLAIN_STICKER',
        plain_contact: 'PLAIN_CONTACT',
        plain_audio: 'PLAIN_AUDIO',
        plain_video: 'PLAIN_VIDEO',
        plain_live: 'PLAIN_LIVE',
        plain_location: 'PLAIN_LOCATION',
        transfer_message: 'SYSTEM_ACCOUNT_SNAPSHOT',
        app_card: 'APP_CARD',
        app_button_group: 'APP_BUTTON_GROUP'
      }.freeze

      MESSAGE_CATEGORIES.each do |method_name, category|
        define_method(method_name) do |options|
          base_message_params(options.merge(category:))
        end
      end

      def recall_message_params(message_id, options)
        raise 'recipient_id is required!' if options[:recipient_id].nil?

        base_message_params(
          options.merge(
            category: 'MESSAGE_RECALL',
            data: {
              message_id:
            }
          )
        )
      end

      # base format of message params
      def base_message_params(options)
        data = options[:data].is_a?(String) ? options[:data] : options[:data].to_json
        {
          conversation_id: options[:conversation_id],
          recipient_id: options[:recipient_id],
          representative_id: options[:representative_id],
          category: options[:category],
          status: 'SENT',
          quote_message_id: options[:quote_message_id],
          message_id: options[:message_id] || SecureRandom.uuid,
          # opt-in silent delivery; key is omitted unless requested (mirrors Go omitempty)
          silent: (options[:silent] ? true : nil),
          data_base64: Support::Base64.encode64(data)
        }.compact
      end

      # read the gzipped message form websocket
      def ws_message(data)
        data = data.pack('c*') if data.is_a?(Array)
        raise MixinBot::ArgumentError, 'data should be String or Array of integer' unless data.is_a?(String)

        io = StringIO.new(data, 'rb')
        gzip = Zlib::GzipReader.new io
        msg = gzip.read
        gzip.close

        msg
      end

      # gzip the message for websocket
      def write_ws_message(params:, action: 'CREATE_MESSAGE')
        msg = {
          id: SecureRandom.uuid,
          action:,
          params:
        }.to_json

        io = StringIO.new
        gzip = Zlib::GzipWriter.new io
        gzip.write msg
        gzip.close
        io.string.unpack('c*')
      end

      # use HTTP to send message
      def send_text_message(options)
        send_message plain_text(options)
      end

      def send_image_message(options)
        send_message plain_image(options)
      end

      def send_file_message(options)
        send_message plain_data(options)
      end

      def send_post_message(options)
        send_message plain_post(options)
      end

      def send_contact_message(options)
        send_message plain_contact(options)
      end

      def send_app_card_message(options)
        send_message app_card(options)
      end

      def send_app_button_group_message(options)
        send_message app_button_group(options)
      end

      def send_sticker_message(options)
        send_message plain_sticker(options)
      end

      def send_audio_message(options)
        send_message plain_audio(options)
      end

      def send_video_message(options)
        send_message plain_video(options)
      end

      def send_live_message(options)
        send_message plain_live(options)
      end

      def send_location_message(options)
        send_message plain_location(options)
      end

      def send_transfer_message(options)
        send_message transfer_message(options)
      end

      def recall_message(message_id, options)
        send_message [recall_message_params(message_id, options)]
      end

      def send_plain_messages(messages)
        send_message messages
      end

      def acknowledge_message(message_id, status: 'READ', access_token: nil)
        payload = { message_id:, status: }
        client.post '/acknowledgements', payload, access_token:
      end
      alias send_acknowledgement acknowledge_message

      def acknowledge_messages(messages, access_token: nil)
        client.post '/acknowledgements', *messages, access_token:
      end
      alias send_acknowledgements acknowledge_messages

      # http post request
      def send_message(payload)
        path = '/messages'

        if payload.is_a? Hash
          client.post path, **payload
        elsif payload.is_a? Array
          client.post path, *payload
        end
      end
    end
  end
end

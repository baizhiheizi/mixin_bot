# frozen_string_literal: true

module MixinBot
  class API
    module Attachment
      # Sample Response
      # {
      #   "data":{
      #     "type":"attachment",
      #     "attachment_id":"7a54e394-1626-4cd4-b967-543932c2a032",
      #     "upload_url":"https://moments-shou-tv.s3.amazonaws.com/mixin/attachments/xxx",
      #     "view_url":"https://moments.shou.tv/mixin/attachments/1526305123xxxx"
      #   }
      # }
      # Once get the upload_url, use it to upload the your file via PUT request
      def create_attachment(access_token: nil)
        path = '/attachments'
        client.post path, access_token:
      end

      def upload_attachment(file)
        attachment = create_attachment['data']

        url = attachment.delete('upload_url')
        conn = build_upload_connection(url)

        headers = {
          'x-amz-acl' => 'public-read',
          'Content-Type' => 'application/octet-stream'
        }
        length =
          if file.is_a?(String)
            file.bytesize
          else
            total =
              if file.respond_to?(:size)
                file.size
              elsif file.respond_to?(:stat)
                file.stat.size
              elsif file.respond_to?(:length)
                file.length
              end
            total && file.respond_to?(:pos) ? [total - file.pos, 0].max : total
          end
        headers['Content-Length'] = length.to_s if length

        conn.put(url, file, headers:)

        attachment
      end

      def attachment(attachment_id, access_token: nil)
        path = format('/attachments/%<id>s', id: attachment_id)
        client.get path, access_token:
      end

      private

      def build_upload_connection(url)
        HTTP::Transport.new(
          url:,
          proxy: config.proxy_config,
          timeout: config.http_timeout,
          debug: config.debug,
          json_decoder: nil,
          raise_error: true
        )
      end
    end
  end
end

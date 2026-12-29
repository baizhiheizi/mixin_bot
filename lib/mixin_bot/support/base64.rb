# frozen_string_literal: true

module MixinBot
  module Support
    # Pure-Ruby Base64 codec backed by Array#pack / String#unpack1 so Ruby 4.0+
    # consumers do not need the bundled `base64` gem.
    module Base64
      module_function

      def encode64(bin)
        [bin].pack('m')
      end

      def decode64(str)
        str.unpack1('m')
      end

      def strict_encode64(bin)
        [bin].pack('m0')
      end

      def strict_decode64(str)
        str.unpack1('m0')
      end

      def urlsafe_encode64(bin, padding: true)
        encoded = strict_encode64(bin)
        encoded.tr!('+/', '-_')
        encoded.delete!('=') unless padding
        encoded
      end

      def urlsafe_decode64(str)
        raise ::ArgumentError, 'invalid base64' unless str.is_a?(String) && str.match?(/\A[A-Za-z0-9\-_=]*\z/)

        padded =
          if str.end_with?('=')
            str
          else
            rem = str.bytesize % 4
            raise ::ArgumentError, 'invalid base64' if rem == 1

            rem.zero? ? str : str + ('=' * (4 - rem))
          end

        padded.tr('-_', '+/').unpack1('m0')
      end
    end
  end
end

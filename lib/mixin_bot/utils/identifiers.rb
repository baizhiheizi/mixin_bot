# frozen_string_literal: true

module MixinBot
  module Utils
    # Deterministic UUID, conversation ID, checksum, and slice helpers.
    module Identifiers
      def generate_unique_uuid(uuid1, uuid2)
        md5_uuid_v3([uuid1, uuid2].min, [uuid1, uuid2].max)
      end

      def unique_uuid(*uuids)
        list = uuids.flatten.compact.sort
        result = list.first
        list.each_with_index do |uuid, index|
          result = generate_unique_uuid(result, uuid) if index.positive?
        end
        result
      end

      def generate_group_conversation_id(user_ids:, name:, owner_id:, random_id: nil)
        gid = unique_uuid(owner_id, name)
        gid = unique_uuid(gid, random_id || SecureRandom.uuid)
        user_ids.sort.each { |participant| gid = unique_uuid(gid, participant) }
        gid
      end

      def generate_user_checksum(sessions)
        list = Array(sessions).map do |session|
          session.is_a?(Hash) ? session['session_id'] || session[:session_id] : session.session_id
        end.compact.sort
        return '' if list.empty?

        ::Digest::MD5.hexdigest(list.join)
      end

      def chunked(source, size)
        source.each_slice(size).to_a
      end

      def make_unique_string_slice(strings)
        strings.uniq
      end

      def unique_object_id(*args)
        md5_uuid_v3(*args.flatten.compact.map(&:to_s))
      end

      def generate_trace_from_hash(hash, output_index = 0)
        suffix = [output_index].pack('c*') if output_index.positive? && output_index < 256
        md5_uuid_v3(hash, suffix)
      end
    end
  end
end

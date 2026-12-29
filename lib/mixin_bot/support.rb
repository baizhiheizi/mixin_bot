# frozen_string_literal: true

require_relative 'support/base64'

module MixinBot
  # Zero-monkey-patch helpers replacing ActiveSupport core extensions used
  # across MixinBot.
  module Support
    module_function

    def blank?(value)
      case value
      when nil, false
        true
      when true
        false
      when String, Symbol
        value.empty? || !/\S/.match?(value.to_s)
      when Array, Hash
        value.empty?
      else
        value.respond_to?(:empty?) ? value.empty? : !value
      end
    end

    def present?(value)
      !blank?(value)
    end

    def presence(value)
      value if present?(value)
    end

    def compact_blank(hash)
      return hash unless hash.is_a?(Hash)

      hash.each_with_object({}) do |(key, value), out|
        out[key] = value unless blank?(value)
      end
    end

    def stringify_keys(hash)
      return hash unless hash.is_a?(Hash)

      hash.transform_keys(&:to_s)
    end

    def symbolize_keys(hash)
      return hash unless hash.is_a?(Hash)

      hash.transform_keys { |key| key.is_a?(String) ? key.to_sym : key }
    end

    def deep_stringify_keys(value)
      case value
      when Hash
        value.each_with_object({}) { |(key, val), out| out[key.to_s] = deep_stringify_keys(val) }
      when Array
        value.map { |item| deep_stringify_keys(item) }
      else
        value
      end
    end

    def indifferent_hash(value)
      return nil if value.nil?

      IndifferentHash.from(value)
    end

    # Hash subclass with string-normalized keys for symbol/string lookup and
    # mutation without patching ::Hash.
    class IndifferentHash < Hash
      def self.from(hash)
        return hash if hash.is_a?(self)
        raise ::ArgumentError, 'expected a Hash' unless hash.is_a?(Hash)

        result = new
        hash.each { |key, value| result[key] = value }
        result
      end

      def self.[](*args)
        return from(args.first) if args.size == 1 && args.first.is_a?(Hash)

        result = new
        super.each { |key, value| result[key] = value }
        result
      end

      def []=(key, value)
        super(convert_key(key), convert_value(value))
      end
      alias store []=

      def [](key)
        super(convert_key(key))
      end

      def fetch(key, *, &)
        super(convert_key(key), *, &)
      end

      def fetch_values(*keys, &)
        super(*keys.map { |key| convert_key(key) }, &)
      end

      def key?(key)
        super(convert_key(key))
      end
      alias include? key?
      alias has_key? key?
      alias member? key?

      def delete(key, &)
        super(convert_key(key), &)
      end

      def dig(key, *rest)
        value = self[key]
        return value if rest.empty?
        return nil unless value.respond_to?(:dig)

        value.dig(*rest)
      end

      def slice(*keys)
        result = self.class.new
        keys.each do |key|
          converted = convert_key(key)
          result[converted] = self[converted] if key?(converted)
        end
        result
      end

      def except(*keys)
        result = dup
        keys.each { |key| result.delete(key) }
        result
      end

      def merge(*others, &)
        dup.merge!(*others, &)
      end

      def merge!(*others)
        others.each do |other|
          other.each do |key, value|
            converted = convert_key(key)
            self[converted] =
              if block_given? && key?(converted)
                yield(converted, self[converted], value)
              else
                value
              end
          end
        end
        self
      end
      alias update merge!

      def values_at(*keys)
        keys.map { |key| self[key] }
      end

      def with_indifferent_access
        self
      end

      def stringify_keys
        to_h
      end

      private

      def convert_key(key)
        key.is_a?(Symbol) ? key.to_s : key
      end

      def convert_value(value)
        return value if value.is_a?(self.class)

        case value
        when Hash
          self.class.from(value)
        when Array
          value.map { |item| convert_value(item) }
        else
          value
        end
      end
    end
  end
end

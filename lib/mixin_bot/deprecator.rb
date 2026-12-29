# frozen_string_literal: true

module MixinBot
  # Lightweight deprecation reporter replacing ActiveSupport::Deprecation.
  class Deprecator
    attr_accessor :behavior

    def initialize(deprecation_horizon = '2.0', gem_name = 'MixinBot', behavior: :stderr)
      @deprecation_horizon = deprecation_horizon
      @gem_name = gem_name
      @behavior = behavior
    end

    def warn(message = nil)
      text = "DEPRECATION WARNING: #{message}"
      case behavior
      when :silence, nil, false
        nil
      when :raise
        raise text
      when :stderr
        Kernel.warn(text)
      else
        if behavior.respond_to?(:call)
          behavior.call(text, caller_locations(1))
        else
          Kernel.warn(text)
        end
      end
    end
  end
end

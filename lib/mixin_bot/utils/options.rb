# frozen_string_literal: true

module MixinBot
  module Utils
    ##
    # Initialization options keyed by Symbol or String, as
    # +with_indifferent_access+ accepts them, without its cost for the
    # Symbol-keyed calls that are the common case.
    #
    # @api private
    module Options
      module_function

      ##
      # Returns +args+ with every key a Symbol, or +args+ itself when they
      # already are. A key that is neither is named by what +to_s+ gives.
      #
      # @param args [Hash] options
      # @return [Hash]
      #
      def symbolize(args)
        args.keys.all?(Symbol) ? args : args.transform_keys(&:to_sym)
      end
    end
  end
end

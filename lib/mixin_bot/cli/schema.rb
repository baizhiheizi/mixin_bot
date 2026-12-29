# frozen_string_literal: true

module MixinBot
  ##
  # Builds clispec-shaped schema documents for mixinbot directly from the
  # declarative command registry in {MixinBot::CLI}.
  #
  module CLISchema
    MUTATING_COMMANDS = %w[
      transfer legacy-transfer safetransfer authcode updatetip saferegister pay
    ].freeze

    MUTATING_API_METHOD_PREFIXES = %w[
      create_ update_ delete_ send_ post_ authorize_ safe_register migrate_
      build_inscribe transfer_app upload_
    ].freeze

    module_function

    def build
      {
        'name' => 'mixinbot',
        'version' => MixinBot::VERSION,
        'license' => 'MIT',
        'commands' => CLI.schema_definitions,
        'errors' => CLIErrors.schema_errors,
        'api_method_count' => CLIHelpers.api_callable_methods.size,
        'api_method_registry' => 'mixinbot list -o json'
      }
    end

    def mutating_api_method?(method_name)
      name = method_name.to_s
      MUTATING_API_METHOD_PREFIXES.any? { |prefix| name.start_with?(prefix) }
    end
  end
end

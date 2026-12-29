# frozen_string_literal: true

require 'optparse'

module MixinBot
  # Lightweight zero-dependency CLI framework built on stdlib OptionParser.
  #
  # A single declarative command registry drives argument parsing, help text,
  # subcommand dispatch, `CLI.all_commands`, and `CLISchema` generation.
  module CLIRunner
    OptionSpec = Struct.new(:name, :key, :type, :aliases, :default, :required, :desc, :enum, keyword_init: true) do
      def flag_name
        "--#{name.to_s.tr('_', '-')}"
      end

      def to_schema
        entry = { 'name' => flag_name, 'type' => schema_type, 'required' => required ? true : false }
        entry['default'] = default unless default.nil?
        entry['enum'] = enum if enum
        entry['aliases'] = aliases if aliases && !aliases.empty?
        entry['description'] = desc if desc
        entry
      end

      def schema_type
        case type
        when :numeric then 'integer'
        when :boolean then 'boolean'
        when :array then 'array'
        when :hash then 'object'
        else 'string'
        end
      end
    end

    CommandSpec = Struct.new(:name, :method_name, :description, :long_description, :options,
                             :positional_args, :mutating, :mutating_note, :output_fields,
                             :subcommand_class, :include_in_schema, keyword_init: true) do
      def to_schema(global_args:)
        args = Array(positional_args).map(&:dup)
        args.concat(Array(options).map(&:to_schema))
        entry = {
          'name' => name,
          'description' => description,
          'mutating' => mutating.nil? ? false : mutating,
          'args' => args
        }
        entry['mutating_note'] = mutating_note if mutating_note
        entry['output_fields'] = output_fields if output_fields
        entry['global_args'] = global_args
        entry
      end
    end

    module ClassMethods
      def class_options
        @class_options ||= []
      end

      def command_specs
        @command_specs ||= {}
      end

      def all_commands
        command_specs.merge(
          'help' => CommandSpec.new(
            name: 'help',
            method_name: :help,
            description: 'Describe available commands or one specific command',
            options: [],
            positional_args: [{ 'name' => 'COMMAND', 'type' => 'string', 'required' => false }],
            mutating: false,
            include_in_schema: false
          )
        )
      end

      def subcommands
        @subcommands ||= {}
      end

      def class_option(name, type: :string, aliases: nil, default: nil, required: false, desc: nil, enum: nil)
        class_options << build_option_spec(name, type:, aliases:, default:, required:, desc:, enum:)
      end

      def desc(usage, description)
        @pending_desc = [usage, description]
      end

      def long_desc(text)
        @pending_long_desc = text
      end

      def option(name, type: :string, aliases: nil, default: nil, required: false, desc: nil, enum: nil)
        pending_options << build_option_spec(name, type:, aliases:, default:, required:, desc:, enum:)
      end

      def command_meta(mutating: false, mutating_note: nil, output_fields: nil, args: nil, include_in_schema: true)
        @pending_meta = { mutating:, mutating_note:, output_fields:, args:, include_in_schema: }
      end

      def subcommand(name, klass)
        usage, description = @pending_desc || [name.to_s, "Subcommands for #{name}"]
        meta = @pending_meta || {}
        clear_pending!
        subcommands[name.to_s] = klass
        command_specs[name.to_s] = CommandSpec.new(
          name: name.to_s,
          method_name: name.to_sym,
          description: description,
          options: [],
          positional_args: parse_usage_args(usage, name.to_s),
          mutating: meta.fetch(:mutating, false),
          subcommand_class: klass,
          include_in_schema: meta.fetch(:include_in_schema, true)
        )
      end

      def method_added(method_name)
        super
        return unless @pending_desc

        usage, description = @pending_desc
        cmd_name = usage.to_s.split(/\s+/).first
        meta = @pending_meta || {}
        command_specs[cmd_name] = CommandSpec.new(
          name: cmd_name,
          method_name: method_name,
          description: description,
          long_description: @pending_long_desc,
          options: pending_options.dup,
          positional_args: meta[:args] || parse_usage_args(usage, cmd_name),
          mutating: meta.fetch(:mutating, false),
          mutating_note: meta[:mutating_note],
          output_fields: meta[:output_fields],
          include_in_schema: meta.fetch(:include_in_schema, true)
        )
        clear_pending!
      end

      def exit_on_failure?
        false
      end

      def start(argv = ARGV, debug: false)
        _ = debug
        args = Array(argv).map(&:to_s)
        global_opts, rest = extract_options(args, class_options, allow_unknown: true)

        if rest.empty? || %w[help -h --help].include?(rest.first)
          print_help(rest[1])
          return
        end

        cmd_name = rest.shift
        spec = command_specs[cmd_name]
        return handle_unknown_command(cmd_name) unless spec

        if spec.subcommand_class
          spec.subcommand_class.start_with_parent(rest, global_opts, exit_on_failure: exit_on_failure?)
        else
          run_command(spec, rest, global_opts, {})
        end
      end

      def start_with_parent(args, parent_opts, exit_on_failure: exit_on_failure?)
        local_opts, rest = extract_options(args, class_options, allow_unknown: true)
        if rest.empty? || %w[help -h --help].include?(rest.first)
          print_help(rest[1])
          return
        end

        cmd_name = rest.shift
        spec = command_specs[cmd_name]
        return handle_unknown_command(cmd_name, exit_on_failure:) unless spec

        run_command(spec, rest, local_opts, parent_opts, exit_on_failure:)
      end

      def schema_global_args
        class_options.map(&:to_schema)
      end

      def schema_definitions(prefix: nil, global_args: schema_global_args)
        defs = []
        command_specs.each_value do |spec|
          next unless spec.include_in_schema

          full_name = prefix ? "#{prefix} #{spec.name}" : spec.name
          entry = spec.to_schema(global_args:)
          entry['name'] = full_name
          defs << entry
          next unless spec.subcommand_class

          defs.concat(spec.subcommand_class.schema_definitions(prefix: full_name, global_args:))
        end
        defs
      end

      def print_help(target = nil)
        spec = target && command_specs[target]
        if spec
          puts "#{spec.name} - #{spec.description}"
          puts "\n#{spec.long_description}" if spec.long_description
          spec.options.each do |opt|
            puts format('  %<flag>-20s %<desc>s', flag: opt.flag_name, desc: opt.desc)
          end
          return
        end

        puts 'Commands:'
        command_specs.sort.each do |name, cmd|
          puts format('  %<name>-20s %<desc>s', name:, desc: cmd.description)
        end
      end

      private

      def pending_options
        @pending_options ||= []
      end

      def clear_pending!
        @pending_desc = nil
        @pending_long_desc = nil
        @pending_options = []
        @pending_meta = nil
      end

      def build_option_spec(name, type:, aliases:, default:, required:, desc:, enum:)
        OptionSpec.new(
          name: name.to_s,
          key: name.to_sym,
          type: type,
          aliases: Array(aliases).compact,
          default: default,
          required: required,
          desc: desc,
          enum: enum
        )
      end

      def parse_usage_args(usage, cmd_name)
        tokens = usage.to_s.split(/\s+/).drop(1)
        tokens.filter_map do |token|
          next if token == 'SUBCOMMAND'

          optional = token.start_with?('[') && token.end_with?(']')
          clean = token.delete('[]')
          type = cmd_name == 'unique' ? 'array' : 'string'
          { 'name' => clean, 'type' => type, 'required' => !optional }
        end
      end

      def run_command(spec, rest, base_opts, parent_opts, exit_on_failure: exit_on_failure?)
        cmd_opts, positional = extract_options(rest, spec.options, allow_unknown: false)
        merged = base_opts.merge(cmd_opts)
        validate_required_options!(spec.options, merged)

        instance = new(merged, parent_opts)
        instance.public_send(spec.method_name, *positional)
      rescue OptionParser::ParseError, ::ArgumentError => e
        warn "Error: #{e.message}"
        exit(1) if exit_on_failure
        raise
      end

      def handle_unknown_command(cmd_name, exit_on_failure: exit_on_failure?)
        warn "Error: unknown command '#{cmd_name}'"
        exit(1) if exit_on_failure
      end

      def validate_required_options!(specs, values)
        missing = specs.select { |s| s.required && (values[s.key].nil? || values[s.key] == '') }
        return if missing.empty?

        flags = missing.map(&:flag_name).join(', ')
        raise OptionParser::MissingArgument, "missing required option(s): #{flags}"
      end

      def extract_options(args, specs, allow_unknown:)
        values = default_option_values(specs)
        index = build_option_index(specs)
        positional = []
        i = 0

        while i < args.length
          token = args[i]
          break if token == '--' && (i += 1)

          if token.start_with?('-') && token != '-'
            consumed, matched = consume_option(args, i, index, values)
            if matched
              i += consumed
              next
            end
            raise OptionParser::InvalidOption, token unless allow_unknown
          end

          positional << token
          i += 1
        end

        positional.concat(args[i..]) if i < args.length
        [values, positional]
      end

      def default_option_values(specs)
        specs.to_h { |spec| [spec.key, spec.default.nil? ? nil : dup_value(spec.default)] }.compact
      end

      def dup_value(value)
        value.is_a?(Array) || value.is_a?(Hash) ? value.dup : value
      end

      def build_option_index(specs)
        specs.each_with_object({}) do |spec, map|
          map[spec.flag_name] = spec
          spec.aliases.each { |al| map[al] = spec }
        end
      end

      def consume_option(args, idx, index, values)
        token = args[idx]
        if token.start_with?('--no-')
          spec = index["--#{token.delete_prefix('--no-')}"]
          if spec&.type == :boolean
            values[spec.key] = false
            return [1, true]
          end
        end

        flag, inline = token.split('=', 2)
        spec = index[flag]
        return [1, false] unless spec

        assign_option(spec, args, idx, inline, values)
      end

      def assign_option(spec, args, idx, inline, values)
        return assign_boolean(spec, inline, values) if spec.type == :boolean
        return assign_array(spec, args, idx, inline, values) if spec.type == :array
        return assign_hash(spec, args, idx, inline, values) if spec.type == :hash

        raw, consumed = fetch_raw_value(spec, args, idx, inline)
        values[spec.key] = coerce_scalar(spec, raw)
        [consumed, true]
      end

      def assign_boolean(spec, inline, values)
        values[spec.key] = inline.nil? || %w[true 1 yes].include?(inline.downcase)
        [1, true]
      end

      def assign_array(spec, args, idx, inline, values)
        unless inline.nil?
          values[spec.key] = inline.split(',')
          return [1, true]
        end

        items = []
        cursor = idx + 1
        while cursor < args.length && !args[cursor].start_with?('-')
          items.concat(args[cursor].split(','))
          cursor += 1
        end
        raise OptionParser::MissingArgument, spec.flag_name if items.empty?

        values[spec.key] = items
        [cursor - idx, true]
      end

      def assign_hash(spec, args, idx, inline, values)
        pairs = inline.nil? ? collect_hash_pairs(args, idx + 1) : [inline]
        raise OptionParser::MissingArgument, spec.flag_name if pairs.empty?

        parsed = pairs.each_with_object({}) do |pair, acc|
          k, v = pair.split(/[:=]/, 2)
          acc[k] = v.to_s
        end
        values[spec.key] = (values[spec.key] || {}).merge(parsed)
        [inline.nil? ? pairs.size + 1 : 1, true]
      end

      def collect_hash_pairs(args, start_idx)
        pairs = []
        cursor = start_idx
        while cursor < args.length && !args[cursor].start_with?('-')
          pairs << args[cursor]
          cursor += 1
        end
        pairs
      end

      def fetch_raw_value(spec, args, idx, inline)
        return [inline, 1] unless inline.nil?

        raw = args[idx + 1]
        raise OptionParser::MissingArgument, spec.flag_name if raw.nil?

        [raw, 2]
      end

      def coerce_scalar(spec, raw)
        if spec.type == :numeric
          raw.include?('.') ? Float(raw) : Integer(raw, 10)
        elsif spec.enum && !spec.enum.include?(raw)
          raise OptionParser::InvalidArgument, "Expected #{spec.flag_name} to be one of: #{spec.enum.join(', ')}"
        else
          raw
        end
      rescue ::ArgumentError
        raise OptionParser::InvalidArgument, "Invalid numeric value for #{spec.flag_name}: #{raw}"
      end
    end

    class Base
      extend ClassMethods

      attr_accessor :options, :parent_options

      def initialize(options = {}, parent_options = {})
        @options = options || {}
        @parent_options = parent_options || {}
      end
    end
  end
end

# frozen_string_literal: true

require 'test_helper'
require 'mixin_bot/cli'

module MixinBot
  # Keeps the Markdown documentation consistent with the code: every relative
  # link must resolve to a file and heading, `api.method` / `MixinBot.`
  # references must name something that exists, and every `mixinbot` command
  # shown in a code sample must be registered.
  class DocsTest < Minitest::Test
    ROOT = File.expand_path('../..', __dir__)
    REPO_URL = 'https://github.com/an-lee/mixin_bot/blob/main/'
    DOCS = [
      'README.md', 'AGENTS.md', 'llms.txt',
      *Dir[File.join(ROOT, 'docs/**/*.md')].map { |path| path.delete_prefix("#{ROOT}/") }
    ].freeze

    LINK = /\[[^\]]*\]\(([^)\s]+)\)/
    FENCED = /^```[^\n]*\n.*?^```/m
    API_METHOD = %r{(?<![\w/:.])api\.([a-z_]\w*[?!]?)(?![\w.-]+)}
    UTILS_METHOD = /(?<![\w:.])MixinBot\.utils\.([a-z_]\w*[?!]?)(?![\w.-]+)/
    GEM_METHOD = /(?<![\w:.])MixinBot\.([a-z_]\w*[?!]?)(?![\w.-]+)/
    CLI_COMMAND = /\Amixinbot ([a-z][a-z0-9_-]*)/

    def test_links_resolve
      problems = []

      each_doc do |path, text|
        text.scan(LINK).flatten.each do |target|
          file, anchor = target.split('#', 2)
          if file.start_with?(REPO_URL)
            file = file.delete_prefix(REPO_URL)
          elsif file.match?(%r{\Ahttps?://})
            next
          end

          resolved = file.empty? ? File.join(ROOT, path) : File.expand_path(file, File.dirname(File.join(ROOT, path)))
          unless File.exist?(resolved)
            problems << "#{path}: broken link #{target}"
            next
          end

          next unless anchor && resolved.end_with?('.md')

          problems << "#{path}: no heading ##{anchor} in #{file}" unless headings(resolved).include?(anchor)
        end
      end

      assert_empty problems, problems.join("\n")
    end

    def test_method_references_exist
      problems = []

      each_doc do |path, text|
        text.scan(API_METHOD).flatten.each do |name|
          next if MixinBot::API.method_defined?(name) || MixinBot::API.private_method_defined?(name)

          problems << "#{path}: API has no method ##{name}"
        end
        text.scan(UTILS_METHOD).flatten.each do |name|
          problems << "#{path}: MixinBot.utils has no method #{name}" unless MixinBot::Utils.respond_to?(name)
        end
        text.scan(GEM_METHOD).flatten.each do |name|
          problems << "#{path}: MixinBot has no method .#{name}" unless MixinBot.respond_to?(name)
        end
      end

      assert_empty problems, problems.join("\n")
    end

    def test_cli_commands_exist
      known = MixinBot::CLI.all_commands.keys.map { |name| name.tr('_', '-') }
      problems = []

      each_doc do |path, text|
        samples = text.scan(FENCED).flat_map(&:lines) + text.gsub(FENCED, '').scan(/`([^`\n]+)`/).flatten
        samples.filter_map { |sample| sample.match(CLI_COMMAND)&.[](1) }.each do |name|
          problems << "#{path}: no mixinbot command #{name}" unless known.include?(name)
        end
      end

      assert_empty problems, problems.join("\n")
    end

    private

    def each_doc
      DOCS.each { |path| yield path, File.read(File.join(ROOT, path)) }
    end

    # GitHub-style anchors of the Markdown headings outside fenced blocks.
    def headings(file)
      fenced = false
      File.readlines(file).filter_map do |line|
        fenced = !fenced if line.start_with?('```')
        next if fenced

        title = line.match(/^\#{1,6}\s+(.+?)\s*$/)&.[](1)
        next unless title

        title.downcase.gsub(/[^\p{Word}\s-]/, '').strip.gsub(/\s+/, '-')
      end
    end
  end
end

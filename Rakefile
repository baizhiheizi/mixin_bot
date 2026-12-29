# frozen_string_literal: true

require 'bundler'
require 'bundler/gem_tasks'
require 'rake/testtask'

Rake::TestTask.new(:test) do |t|
  t.libs << 'test'
  t.libs << 'lib'
  t.test_files =
    FileList[
      'test/**/*_test.rb',
      'test/**/test_*.rb'
    ].exclude('test/mvm/**').uniq
  t.warning = false
end

require 'rubocop/rake_task'

RuboCop::RakeTask.new

desc 'Run tests with LIVE=1 (real network; requires test/config.yml)'
task :test_live do
  sh({ 'LIVE' => '1' }, 'bundle', 'exec', 'rake', 'test')
end

task default: %i[test rubocop]

Dir.glob('lib/tasks/**/*.rake').each { |r| load r }

require 'yard'

desc 'Generate YARD documentation in doc/ (options in .yardopts)'
task :yard do
  YARD::CLI::Yardoc.run
end

desc 'Generate documentation (alias for yard)'
task doc: :yard

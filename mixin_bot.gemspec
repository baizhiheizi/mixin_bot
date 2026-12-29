# frozen_string_literal: true

$LOAD_PATH.push File.expand_path('lib', __dir__)

require 'mixin_bot/version'

Gem::Specification.new do |s|
  s.required_ruby_version = '>= 4.0.0'

  s.name          = 'mixin_bot'
  s.version       = MixinBot::VERSION
  s.authors       = ['an-lee']
  s.email         = ['an.lee.work@gmail.com']
  s.homepage      = 'https://github.com/an-lee/mixin_bot'
  s.summary       = 'A Ruby SDK for Mixin Network'
  s.description   = 'An API wrapper for Mixin Network'
  s.license       = 'MIT'
  s.files         = Dir[
    '{app,config,db,lib}/**/*',
    'docs/agent/**/*',
    'examples/*',
    'llms.txt',
    'AGENTS.md',
    'README.md',
    'CHANGELOG.md',
    'API_COVERAGE.md',
    'MIT-LICENSE'
  ]
  s.require_paths = ['lib']
  s.executables   = ['mixinbot']

  s.add_dependency 'bigdecimal', '>= 3.1'
  s.add_dependency 'blake3-rb', '~> 1.5'
  s.add_dependency 'rbnacl', '~> 7.1'

  s.metadata['rubygems_mfa_required'] = 'true'
end

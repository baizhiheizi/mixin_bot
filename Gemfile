# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

gem 'activejob' # dev-only: outputs poller ProcessingJob tests
gem 'async', '~> 2.0' # dev-only: optional Blaze WebSocket reactor tests
gem 'async-websocket', '~> 0.30' # dev-only: optional Blaze WebSocket reactor tests
# dev-only: the oracle the gem's own MixinBot::Utils::Base58 is checked against
gem 'base58'
gem 'benchmark' # dev-only: used by benchmark/batches.rb (not a default gem on Ruby 4)
# 0.5.17+ pulls openssl ~> 3.3 (works on Ruby 4); older 0.5.x pinned openssl < 4 and broke Ruby 4.
gem 'eth', '>= 0.5.17', '< 0.6' # dev-only: optional MVM tests
gem 'fastimage'
# Temporary until ffi (> 1.17.4) and prism (> 2.3.0) publish Ruby 4.1 precompiled gems.
gem 'ffi', force_ruby_platform: true
gem 'jose', '~> 1.1' # dev-only: oracle tests for curve math, JWT, and OAEP decrypt
gem 'minitest-reporters'
gem 'minitest-stub-const'
gem 'prism', force_ruby_platform: true
gem 'pry'
gem 'puma' # dev-only: used by the blaze puma plugin tests
gem 'railties' # dev-only: test harness for the Rails generators
gem 'rake'
gem 'rdoc'
gem 'rubocop'
gem 'rubocop-rake'
gem 'webmock'
gem 'yard'

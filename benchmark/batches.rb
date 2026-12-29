# frozen_string_literal: true

# bundle exec ruby benchmark/batches.rb [path/to/other/lib]
# Real encryption and receipt bookkeeping, with the HTTP calls replaced locally.
require 'bundler/setup'
require 'base64'
require 'benchmark'
$LOAD_PATH.unshift File.expand_path(ARGV.fetch(0)) if ARGV[0]
require 'mixin_bot'
require 'mixin_bot/cli'
require 'mixin_bot/blaze/router'
require 'mixin_bot/outputs/memory_stores'
require 'mixin_bot/outputs/poller'

def measure(label, iterations, &operation)
  operation.call
  samples = Array.new(5) do
    GC.start
    Benchmark.realtime { iterations.times(&operation) } * 1_000_000 / iterations
  end
  puts format('%<label>-48s %<time>10.2f us (median)', label:, time: samples.sort[2])
end

public_key, signing_key = MixinBot.utils.ed25519_keypair
api = MixinBot::API.new(app_id: SecureRandom.uuid, session_private_key: signing_key)
def api.client = self
def api.safe_outputs(**) = { 'data' => [] }

def api.post(_path, *requests)
  { 'data' => requests.map { |request| { 'message_id' => request[:message_id], 'state' => 'SUCCESS' } } }
end

recipient_id = SecureRandom.uuid
curve_key = MixinBot.utils.ed25519_pk_to_curve25519(public_key)
sessions = [{ 'session_id' => SecureRandom.uuid, 'public_key' => Base64.urlsafe_encode64(curve_key) }]
store = { recipient_id => sessions }
[1, 100, 1000].each do |size|
  messages = Array.new(size) { { recipient_id:, message_id: SecureRandom.uuid, category: 'ENCRYPTED_TEXT', data: 'hello' } }
  measure("Encrypt and process #{size} messages / 1 recipient", 1000 / size) do
    api.post_encrypted_messages(messages, session_store: store)
  end
end

receipts = MixinBot::Outputs::MemoryReceiptStore.new
bot_app_id = api.config.app_id
10_000.times do |index|
  receipt, = receipts.record!(bot_app_id:, output: { 'output_id' => index.to_s, 'sequence' => index })
  receipts.mark_enqueued!(receipt)
end
poller = MixinBot::Outputs::Poller.new(api:, receipts:, logger: ->(*) {})
measure('Idle poll / 10,000 dispatched receipts', 100) { poller.poll_once }
measure('Resume cursor / 10,000 dispatched receipts', 100) { receipts.cursor_value(bot_app_id:) }

envelope = { 'action' => 'CREATE_MESSAGE', 'data' => { 'category' => 'PLAIN_TEXT' } }
[1, 16, 64].each do |size|
  router = MixinBot::Blaze::Router.new(api:)
  (size - 1).times { |index| router.on("APP_EVENT_#{index}") { :other } }
  router.on(:text) { :text }
  measure("Blaze dispatch / last of #{size} routes", 10_000) { router.call(envelope) }
end

methods = MixinBot::CLIHelpers.api_callable_methods
measure("CLI owner lookup / #{methods.size} API methods", 200) do
  methods.each { |name| MixinBot::CLIHelpers.api_method_owner(name) }
end

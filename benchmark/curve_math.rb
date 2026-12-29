# frozen_string_literal: true

# Benchmarks the curve arithmetic — keypairs, signatures, shared secrets — and
# what is built on it: encrypted messages, ghost keys, Safe and TIP signatures.
# Reports allocated objects and wall time per call.
#
#   bundle exec ruby benchmark/curve_math.rb                  # this checkout
#   bundle exec ruby benchmark/curve_math.rb path/to/lib     # another checkout, for a before/after
#
# Every figure is the minimum of ROUNDS measurements of ITERATIONS calls each,
# taken after GC.compact with GC.stat(:total_allocated_objects) and a
# monotonic clock. Before libsodium a call took several milliseconds, so the
# default iteration count is low; raise it with ITERATIONS= for finer times.

require 'bundler/setup'
require 'base64'
require 'jose'
$LOAD_PATH.unshift File.expand_path(ARGV.fetch(0)) if ARGV[0]

require 'mixin_bot'

ITERATIONS = Integer(ENV.fetch('ITERATIONS', 300))
ROUNDS = Integer(ENV.fetch('ROUNDS', 5))
ASSET = Digest::SHA256.hexdigest('benchmark asset') # 32 undashed hex bytes, as the transaction encoder wants it
UID = '7ed9292d-7c95-4333-aa48-a8c640064186'
OTHER_UID = 'a67c6e87-1c9e-4a1c-b81c-47a9f4f1bff1'
# a scalar below L, as every scalar the gem passes is
SCALAR = 12_345_678_901_234_567_890

def hex(bytes)
  bytes.unpack1('H*')
end

def seed(label)
  Digest::SHA256.digest("benchmark:#{label}")[0, 32]
end

# The MixinBot.utils wrappers exist from the libsodium change on; the JOSE
# calls are what they replaced.
WRAPPERS = MixinBot.utils.respond_to?(:ed25519_keypair)
def ed25519_keypair(seed = nil)
  WRAPPERS ? MixinBot.utils.ed25519_keypair(seed) : JOSE::JWA::Ed25519.keypair(seed)
end

def ed25519_pk_to_curve25519(public_key)
  WRAPPERS ? MixinBot.utils.ed25519_pk_to_curve25519(public_key) : JOSE::JWA::Ed25519.pk_to_curve25519(public_key)
end

def x25519(scalar, point)
  WRAPPERS ? MixinBot.utils.x25519(scalar, point) : JOSE::JWA::X25519.shared_secret(point, scalar)
end

def ed25519_sign(message, signing_key)
  WRAPPERS ? MixinBot.utils.ed25519_sign(message, signing_key) : JOSE::JWA::Ed25519.sign(message, signing_key)
end

def keypair(label)
  ed25519_keypair(seed(label))
end

def report(label, &call)
  allocs = []
  times = []
  ROUNDS.times do
    20.times { call.call } # warm-up
    GC.compact
    allocated = GC.stat(:total_allocated_objects)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    ITERATIONS.times { call.call }
    times << (((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1_000_000) / ITERATIONS)
    allocs << (GC.stat(:total_allocated_objects) - allocated).fdiv(ITERATIONS)
  end
  puts format('%<label>-46s | %<allocs>7.1f allocs | %<us>8.2f us', label:, allocs: allocs.min, us: times.min)
end

alice = keypair('alice')
bob = keypair('bob')
server = keypair('server')
alice_seed = seed('alice')
bob_curve_key = ed25519_pk_to_curve25519(bob[0])
alice_curve_key = ed25519_pk_to_curve25519(alice[0])
peer = keypair('peer')

api = MixinBot::API.new(
  app_id: UID, session_id: UID, session_private_key: hex(alice_seed), server_public_key: hex(server[0])
)

session = lambda do |public_key, session_id|
  { 'session_id' => session_id, 'public_key' => Base64.urlsafe_encode64(public_key, padding: false) }
end
one_session = [session.call(bob_curve_key, UID)]
three_sessions = [session.call(bob_curve_key, UID), session.call(alice_curve_key, OTHER_UID), session.call(bob_curve_key, OTHER_UID)]
data = Base64.urlsafe_encode64('x' * 100, padding: false)
ciphertext = api.encrypt_message(data, one_session)

xin = MixinBot::MainAddress.new(public_key: peer[0] + alice[0]).address
xin_recipient = [{ members: [xin], threshold: 1, mix_address: MixinBot::MixAddress.new(members: [xin], threshold: 1).address }]

spend_seed = seed('spend')
views = [MixinBot.utils.scalar_from_bytes(seed('view')).to_bytes(256)]
raw = MixinBot::Transaction.new(
  version: 5, asset: ASSET, extra: '', references: [],
  inputs: [{ 'hash' => '11' * 32, 'index' => 0 }],
  outputs: [{ 'type' => 0, 'amount' => '1.5', 'keys' => [hex(alice[0])], 'mask' => '22' * 32, 'script' => 'fffe01' }]
).encode.hex
if defined?(MixinBot::Utils::Scalar)
  spend_scalar = MixinBot::Utils::Scalar.clamp(Digest::SHA512.digest(spend_seed)[...32])
  utxo_key = (MixinBot.utils.scalar_from_bytes(views[0]) + spend_scalar).to_bytes(256)
else
  spend_scalar = JOSE::JWA::FieldElement.new(
    JOSE::JWA::X25519.clamp_scalar(Digest::SHA512.digest(spend_seed)[...32]).x, JOSE::JWA::Edwards25519Point::L
  )
  utxo_key = (MixinBot.utils.scalar_from_bytes(views[0]) + spend_scalar).to_bytes(JOSE::JWA::Edwards25519Point::B)
end
utxo = { 'transaction_hash' => '11' * 32, 'output_index' => 0, 'keys' => [hex(peer[0]), hex(MixinBot.utils.shared_public_key(utxo_key))] }
utxos = [utxo]
views_hex = views.map { |view| hex(view) }
spend_key_hex = hex(spend_seed)
sign_safe_transaction = MixinBot::API::Transaction.instance_method(:sign_safe_transaction)

loaded = $LOADED_FEATURES.grep(%r{/mixin_bot\.rb$}).first
puts "ruby #{RUBY_VERSION} | mixin_bot #{MixinBot::VERSION} | #{loaded} | min of #{ROUNDS} x #{ITERATIONS}"
puts '-- libsodium primitives --'
sodium = MixinBot::Utils.const_get(:Sodium)
report('Sodium.ed25519_base_mult') { sodium.ed25519_base_mult(SCALAR) }
report('Sodium.ed25519_point_mult') { sodium.ed25519_point_mult(alice[0], SCALAR) }
report('Sodium.ed25519_add') { sodium.ed25519_add(alice[0], bob[0]) }
# the trusted-operand form exists from the noclamp change on
if sodium.method(:ed25519_add).parameters.map(&:last).include?(:other_is_valid)
  report('Sodium.ed25519_add (other_is_valid:)') { sodium.ed25519_add(alice[0], bob[0], other_is_valid: true) }
end
puts '-- Curve arithmetic --'
report('ed25519_keypair(seed)') { ed25519_keypair(alice_seed) }
report('ed25519_keypair') { ed25519_keypair }
report('ed25519_pk_to_curve25519') { ed25519_pk_to_curve25519(alice[0]) }
report('x25519 (shared secret)') { x25519(alice_curve_key, bob_curve_key) }
report('ed25519_sign (64-byte message)') { ed25519_sign('m' * 64, alice[1]) }
report('utils.sign (one-time key)') { MixinBot.utils.sign("\x77".b * 400, key: alice[1]) }
report('utils.derive_ghost_public_key') { MixinBot.utils.derive_ghost_public_key(alice_seed, peer[0], alice[0], 1) }
puts '-- Encrypted messages --'
report('encrypt_message (100 B / 1 session)') { api.encrypt_message(data, one_session) }
report('encrypt_message (100 B / 3 sessions)') { api.encrypt_message(data, three_sessions) }
report('decrypt_message (100 B / 1 session)') { api.decrypt_message(ciphertext, sk: seed('bob'), si: UID) }
puts '-- Credentials --'
credentials = { app_id: UID, session_id: UID, session_private_key: hex(alice_seed), server_public_key: hex(server[0]) }
report('Configuration.new(seed, server key)') { MixinBot::Configuration.new(**credentials) }
report('generate_shared_key_with_server') { api.generate_shared_key_with_server }
report('access_token (JWT, for scale)') { api.access_token('GET', '/me', '') }
puts '-- Safe / TIP --'
report('generate_safe_keys (1 XIN recipient)') { api.generate_safe_keys(xin_recipient) }
report('sign_safe_transaction (1 input)') do
  sign_safe_transaction.bind_call(api, raw:, utxos:, request: { 'views' => views_hex }, spend_key: spend_key_hex)
end
report('encrypt_tip_pin (TIP:VERIFY:)') { api.encrypt_tip_pin(hex(alice[1]), 'TIP:VERIFY:', '123456') }

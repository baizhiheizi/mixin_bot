# frozen_string_literal: true

# Benchmarks the binary codecs — raw transactions, NFO memos, invoices — and
# the pack_*/unpack_* primitives: allocated objects and wall time per call.
#
#   bundle exec ruby benchmark/binary_codec.rb                  # this checkout
#   bundle exec ruby benchmark/binary_codec.rb path/to/lib     # another checkout, for a before/after
#
# Every figure is the minimum of ROUNDS measurements of ITERATIONS calls each,
# taken after GC.compact with GC.stat(:total_allocated_objects) and a
# monotonic clock.

require 'bundler/setup'
$LOAD_PATH.unshift File.expand_path(ARGV.fetch(0)) if ARGV[0]

# dev-only: the oracle for the gem's own Base58
require 'base58'
require 'mixin_bot'

ITERATIONS = Integer(ENV.fetch('ITERATIONS', 10_000))
ROUNDS = Integer(ENV.fetch('ROUNDS', 5))
ASSET = 'b9f49cf777dc4d03bc54cd1367eebca319f8603ea1ce18910d09e2c540c630d8'
CHAIN = '43d61dcde413450d80b8101d5e903357'
UID = '772e6bef-3bff-4fcc-987d-29bafca74d63'
UUID_MEMBERS = %w[772e6bef-3bff-4fcc-987d-29bafca74d63 3552d116-b29d-4d72-9b24-3ca3b2e0f9c2].freeze
PUBLIC_KEY = %w[
  5866666666666666666666666666666666666666666666666666666666666666
  c9a3f86aae465f0e56513864510f3997561fa2c9e85ea21dc2292309f3cd6022
].pack('H*H*').freeze
HASHES = %w[
  750540f569de3878bd384b1f107d69ce7619a84e29e353530b9d1c5506cf7bc8
  2bbab12bf60343dbb1c2a51a743ea6ec619dc3204b5682c31dbbfe766ca23efc
  7e5c45e3abe0e7e8a30a820225564e7abdb2251cc97cacdd8e9f361c26b346d5
  8428beada0472e2165ed59fe60ef94ea61dea22a9b797be8de11fcf193d60892
].freeze
KEYS = %w[
  2bb389442c8ae58eb333ea763cb3247ba34973e8d9141d94ca105f293a571741
  c5252b99dfed442cc72b32e654dd361933a02ae7281cf0bdf193b427b62e6ac3
  2cbaea606f0a7c36ce3dc9cb8c6cec31c469664b1325387542352e8bf48d8f87
  f2c710583cb6f0f897d9c980bc376b47f9912c07438ad122cfbb70dddd61237b
].freeze
MASKS = %w[
  ccaa1a8b2ac39ba4aeae0a98d0ca587e363c81b6acad91c6f8a1a231d93a6900
  850004515bc8b4c31fe73a881d3e35444067363485228a57a4defedeade1bd50
].freeze
SIGNATURES = ['ab' * 64, 'cd' * 64, 'ef' * 64, '12' * 64].freeze

# The shape of test/mixin_bot/test_transaction.rb: version 3, 4 inputs, 2 outputs.
def transaction(signatures: nil, aggregated: nil)
  {
    version: 3, asset: ASSET, extra: 'memo 中文', signatures:, aggregated:,
    inputs: HASHES.map { |hash| { 'hash' => hash, 'index' => 1 } },
    outputs: [
      { 'amount' => '0.00000002', 'script' => 'fffe01', 'mask' => MASKS[0], 'keys' => [KEYS[0]] },
      { 'amount' => '108.70723596', 'script' => 'fffe02', 'mask' => MASKS[1], 'keys' => KEYS[1, 3] }
    ]
  }
end

def invoice_entries
  [
    MixinBot::InvoiceEntry.new(
      trace_id: '772e6bef-3bff-4fcc-987d-29bafca74d63', asset_id: 'c6d0c728-2624-429b-8e0d-d9d19b6592fa',
      amount: 0.12345678, extra: 'extra one',
      hash_references: ['7ecf9fc49ff4d2e36424b8e53e67aed8cc4e9d08d7cbdca7d8bdb153ed2fcdde']
    ),
    MixinBot::InvoiceEntry.new(
      trace_id: '3552d116-b29d-4d72-9b24-3ca3b2e0f9c2', asset_id: '43d61dcd-e413-450d-80b8-101d5e903357',
      amount: 0.23345678, extra: 'extra two', index_references: [0],
      hash_references: ['4a5f79c76872524c6a4a81b174338584e790f09fb059c39cf2a894de1b3c31c6']
    )
  ]
end

def report(label, &call)
  allocs = []
  times = []
  ROUNDS.times do
    2_000.times { call.call } # warm-up
    GC.compact
    allocated = GC.stat(:total_allocated_objects)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    ITERATIONS.times { call.call }
    times << (((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1_000_000) / ITERATIONS)
    allocs << (GC.stat(:total_allocated_objects) - allocated).fdiv(ITERATIONS)
  end
  puts format('%<label>-46s | %<allocs>7.1f allocs | %<us>8.2f us', label:, allocs: allocs.min, us: times.min)
end

unsigned = transaction
signed = transaction(signatures: [{ 0 => SIGNATURES[0] }, { 2 => SIGNATURES[1] }, { 1 => SIGNATURES[2] }, { 3 => SIGNATURES[0] }])
aggregated = transaction(aggregated: { 'signature' => '99' * 64, 'signers' => [7, 1000, 65_535] })
raw_unsigned = MixinBot::Transaction.new(**unsigned).encode.hex
raw_signed = MixinBot::Transaction.new(**signed).encode.hex
raw_aggregated = MixinBot::Transaction.new(**aggregated).encode.hex
nfo = {
  collection: '4d6d5171-de60-4dfa-bbca-8072b2df87d8', token: 69,
  extra: 'ff20cfcd4be747a165ec26f177b9b5ae6878eb9907434f4d936d0bef76064b4a'
}
nfo_memo = MixinBot::Nfo.new(**nfo).mint_memo
recipient = MixinBot::MixAddress.from_members(members: UUID_MEMBERS, threshold: 2)
entries = invoice_entries
invoice_address = MixinBot::Invoice.new(recipient:, entries:).address
xin_address = MixinBot::MainAddress.new(public_key: PUBLIC_KEY).address
xin_mix_address = MixinBot::MixAddress.from_members(members: [xin_address], threshold: 1).address
base58_payload = recipient.payload + ("\0".b * 4)
base58_digits = Base58.binary_to_base58(base58_payload, :bitcoin)

loaded = $LOADED_FEATURES.grep(%r{/mixin_bot\.rb$}).first
puts "ruby #{RUBY_VERSION} | mixin_bot #{MixinBot::VERSION} | #{loaded} | min of #{ROUNDS} x #{ITERATIONS}"
puts '-- Transaction --'
report('encode unsigned (4 inputs / 2 outputs)') { MixinBot::Transaction.new(**unsigned).encode }
report('encode signed (4 signatures)') { MixinBot::Transaction.new(**signed).encode }
report('encode aggregated (sparse signers)') { MixinBot::Transaction.new(**aggregated).encode }
report('decode unsigned') { MixinBot::Transaction.new(hex: raw_unsigned).decode }
report('decode signed') { MixinBot::Transaction.new(hex: raw_signed).decode }
report('decode aggregated') { MixinBot::Transaction.new(hex: raw_aggregated).decode }
report('utils.encode_raw_transaction') { MixinBot.utils.encode_raw_transaction(unsigned) }
report('utils.decode_raw_transaction') { MixinBot.utils.decode_raw_transaction(raw_signed) }
puts '-- Nfo (NFT memo) --'
report('mint_memo') { MixinBot::Nfo.new(**nfo).mint_memo }
report('decode memo') { MixinBot::Nfo.new(memo: nfo_memo).decode }
report('unique_token_id') { MixinBot::Nfo.new(collection: 'da0d22b0-b966-4f41-b26c-a3202644e226', token: 1).unique_token_id }
puts '-- Invoice --'
report('encode (2 entries)') { MixinBot::Invoice.new(recipient:, entries:) }
report('decode (2 entries)') { MixinBot::Invoice.new(address: invoice_address) }
puts '-- Address --'
report('UUID.new(hex:).packed') { MixinBot::UUID.new(hex: UID).packed }
report('MainAddress.new(public_key:).address') { MixinBot::MainAddress.new(public_key: PUBLIC_KEY).address }
report('XIN decode (repeated address)') { MixinBot::MainAddress.new(address: xin_address).public_key }
# Cycle through more addresses than the validation cache can hold.
addresses = Array.new(512) do |i|
  spend = MixinBot.utils.ed25519_keypair(Digest::SHA256.digest(i.to_s)).first
  MixinBot::MainAddress.new(public_key: spend + PUBLIC_KEY.byteslice(32, 32)).address
end.cycle
report('XIN decode (rotating 512 addresses)') { MixinBot::MainAddress.new(address: addresses.next).public_key }
report('MixAddress.from_members (1 repeated XIN)') { MixinBot::MixAddress.from_members(members: [xin_address], threshold: 1) }
report('MixAddress.from_members (2 UUIDs)') { MixinBot::MixAddress.from_members(members: UUID_MEMBERS, threshold: 2) }
report('MixAddress.parse (2 UUIDs)') { MixinBot::MixAddress.parse(recipient.address) }
report('MixAddress.parse (1 XIN)') { MixinBot::MixAddress.parse(xin_mix_address) }
# Base58 exists from the address change on; skip it for an older tree.
if defined?(MixinBot::Utils::Base58)
  report('Base58.encode (27 B)') { MixinBot::Utils::Base58.encode(base58_payload) }
  report('Base58.decode (27 B)') { MixinBot::Utils::Base58.decode(base58_digits) }
end
puts '-- Utils primitives --'
report('encode_uint16 (Array)') { MixinBot.utils.encode_uint16(300) }
report('encode_int (Array)') { MixinBot.utils.encode_int(150_000_000) }
report('decode_uint16 (Array)') { MixinBot.utils.decode_uint16([8, 240]) }
report('decode_int (Array)') { MixinBot.utils.decode_int([8, 240, 209, 128]) }

# Binary primitives exist from the String-based codec on; skip them for an older tree.
if MixinBot.utils.respond_to?(:pack_uint16)
  report('pack_uint16') { MixinBot.utils.pack_uint16(300) }
  report('pack_int') { MixinBot.utils.pack_int(150_000_000) }
  report('Cursor#read_uint16') { MixinBot::Utils::Cursor.new("\x08\xF0\xD1\x80".b).read_uint16 }
  report('Cursor#read_int') { MixinBot::Utils::Cursor.new("\x08\xF0\xD1\x80".b).read_int(4) }
  [8, 32, 128].each do |size|
    bytes = "\xff".b * size
    report("Cursor#read_int (#{size} B)") { MixinBot::Utils::Cursor.new(bytes).read_int(size) }
  end
end

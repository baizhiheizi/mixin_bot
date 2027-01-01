# frozen_string_literal: true

# Benchmarks MixinBot::Crypto::Blake3 on small vectors, a typical Safe
# transaction, and a Safe transaction near the 4 MiB decoder limit
# (Transaction::SAFE_MAX_EXTRA_SIZE), comparing against a native backend
# when available (blake3-rb's Digest::Blake3 on Ruby 4.0 or stdlib
# Digest::BLAKE3 on Ruby 4.1).
#
#   ruby -Ilib benchmark/blake3.rb                    # loads blake3-rb if installed globally
#   bundle exec ruby benchmark/blake3.rb              # runs within the locked bundle
#   bundle exec ruby benchmark/blake3.rb path/to/lib  # another checkout, for a before/after

$LOAD_PATH.unshift File.expand_path(ARGV.fetch(0)) if ARGV[0]

require 'mixin_bot'

NATIVE_BACKEND = begin
  require 'digest/blake3'
  if defined?(Digest::Blake3)
    ['blake3-rb', Digest::Blake3]
  elsif defined?(Digest::BLAKE3)
    ['stdlib Digest::BLAKE3', Digest::BLAKE3]
  end
rescue LoadError
  nil
end

ASSET = 'b9f49cf777dc4d03bc54cd1367eebca319f8603ea1ce18910d09e2c540c630d8'
KEY = '11' * 32
MASK = '22' * 32

def build_safe_tx(extra_bytes)
  tx = MixinBot::Transaction.new(
    version: MixinBot::Transaction::SAFE_TX_VERSION,
    asset: ASSET,
    extra: 'x'.b * extra_bytes,
    references: [],
    inputs: [{ 'hash' => KEY, 'index' => 0 }],
    outputs: [{ 'type' => 0, 'amount' => '1.5', 'keys' => [KEY], 'mask' => MASK, 'script' => 'fffe01' }]
  )
  hex = tx.encode.hex
  [hex, [hex].pack('H*')]
end

def measure(iterations, &call)
  call.call
  GC.compact
  alloc_start = GC.stat(:total_allocated_objects)
  call.call
  allocs = GC.stat(:total_allocated_objects) - alloc_start

  samples = Array.new(3) do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    iterations.times(&call)
    ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000.0) / iterations
  end
  [samples.min, allocs]
end

typical_hex, typical_raw = build_safe_tx(0)
overhead = typical_raw.bytesize
max_extra = MixinBot::Transaction::SAFE_MAX_EXTRA_SIZE - overhead
large_hex, large_raw = build_safe_tx(max_extra)

cases = [
  ['32 B (ghost key)', 'x'.b * 32, 1000],
  ['64 B (single block)', 'x'.b * 64, 1000],
  ["Typical Safe tx (#{typical_raw.bytesize} B)", typical_raw, 500],
  ['Safe tx + 10 KiB extra', build_safe_tx(10 * 1024)[1], 100],
  ['Safe tx + 100 KiB extra', build_safe_tx(100 * 1024)[1], 20],
  ["Near 4 MiB Safe tx (#{large_raw.bytesize} B)", large_raw, 3]
]

puts "ruby #{RUBY_VERSION} | mixin_bot #{MixinBot::VERSION}"
if NATIVE_BACKEND
  backend_name, backend = NATIVE_BACKEND
  puts "native backend: #{backend_name}"
  puts 'Case                                 |       Native |    Pure Ruby |    Ratio | Ruby allocs'
  puts '-' * 91
else
  puts 'native backend: unavailable'
  puts 'Case                                 |    Pure Ruby | Ruby allocs'
  puts '-' * 66
end

cases.each do |label, data, iters|
  ruby_ms, ruby_allocs = measure(iters) { MixinBot::Crypto::Blake3.digest(data) }
  if NATIVE_BACKEND
    backend_name, backend = NATIVE_BACKEND
    actual = MixinBot::Crypto::Blake3.hexdigest(data)
    expected = backend.hexdigest(data)
    raise "digest mismatch against #{backend_name} on #{label}" unless actual == expected

    native_iters = data.bytesize > 1_000_000 ? 20 : iters
    native_ms, = measure(native_iters) { backend.digest(data) }
    puts format('%<case>-36s | %<native>9.4f ms | %<ruby>9.4f ms | %<ratio>7.1fx | %<allocs>11d',
                case: label, native: native_ms, ruby: ruby_ms, ratio: ruby_ms / native_ms, allocs: ruby_allocs)
  else
    puts format('%<case>-36s | %<ruby>9.4f ms | %<allocs>11d',
                case: label, ruby: ruby_ms, allocs: ruby_allocs)
  end
end

puts "\nEnd-to-end Safe Transaction#decode (pure-Ruby BLAKE3):"
[
  ['Typical Safe tx', typical_hex, 500],
  ['Near 4 MiB Safe tx', large_hex, 3]
].each do |label, hex, iters|
  ms, allocs = measure(iters) { MixinBot::Transaction.new(version: 5, hex:).decode }
  puts format('  %<case>-34s | %<ms>9.4f ms | %<allocs>11d allocs', case: label, ms:, allocs:)
end

# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [5.1.0] - 2027-01-02

### Added

- **Ruby 4.1.0 compatibility and pure-Ruby BLAKE3 (#323).** Added a pure-Ruby BLAKE3 v1.0 implementation (`MixinBot::Crypto::Blake3`) with official test vectors (`0B`–`102400B`), promoted Ruby `4.1` to a required CI test matrix job alongside Ruby `4.0`, and upgraded `Gemfile.lock` to Bundler `4.1.4` and `nokogiri 1.20.0`.

### Changed

- **Reduced core runtime dependencies to 2 direct gems (#323).** Routed all BLAKE3 hashing through `MixinBot::Crypto::Blake3` and kept `required_ruby_version = '>= 4.0.0'` with zero external BLAKE3 or Rust toolchain dependencies.

### Removed

- **`blake3-rb` runtime dependency (#323).** Removed `blake3-rb` from `mixin_bot.gemspec` (along with its transitive `rb_sys` and `rake-compiler-dock` build dependencies) and `require 'digest/blake3'` from `lib/mixin_bot.rb`; `CoreIsolationTest` now blocks `digest/blake3` and `Digest::Blake3`.

## [5.0.0] - 2027-01-01

### Added

- **Safe multisig transfer pipeline (#300).** `API#create_safe_multisig_transfer` builds, verifies, signs, and submits Safe multisig transfers, and `API#create_safe_transfer` auto-routes multi-member UTXOs to it. `Models::SafeMultisigRequest` gains `#signed?`, `#revoked?`, and `#assert_signed!`, plus typed multisig verification errors.
- **Zero-dependency core primitives and services (#313, #314, #315).** Added `MixinBot::HTTP::Transport` and `Response` (stdlib `Net::HTTP` with proxy, timeout, retries on idempotent methods, raw IO stream upload retries, and redacted header logging), `MixinBot::NetworkError` / `TimeoutError` / `ConnectionError`, `MixinBot::Support` (including `Support::Base64` and `Support::IndifferentHash`), `MixinBot::Deprecator`, `MixinBot::CLIRunner` (stdlib `OptionParser`), `MixinBot::Utils::Ed25519Fallback`, and `MixinBot::Utils::Scalar`. Extracted `MixinBot::Safe::*`, `MixinBot::Pin::Cipher`, `MixinBot::EncryptedMessage::Cipher`, and `lib/mixin_bot/crypto/*` services.
- **Experimental Ruby 4.1 CI job (#312).** Added an experimental Ruby 4.1 matrix entry in `.github/workflows/ci.yml`.

### Changed

- **BREAKING: `API#create_multisig_raw_tx` and `API#create_safe_transfer` behavior changes.** `create_multisig_raw_tx` applies `threshold` to the receiver output (validated against `receivers.length`) and derives the change threshold from the input UTXOs; `create_safe_transfer` returns a `SafeMultisigRequest` when spending multi-member UTXOs instead of a submit envelope. Tracked multisig transfers wait in `reconciling` until the trace snapshot confirms.

- **Safe multisig reconciliation resilience.** A revoked multisig request marks the tracked transfer `failed`; retryable API failures and UTXO-drift payload mismatches during reconciliation keep a live request in `reconciling`; and `reconcile_pending!` isolates per-transfer failures so one record cannot abort the batch.

- **BREAKING: Blaze now uses `async-websocket` exclusively (#311).** `API#blaze` now connects through `Async::WebSocket::Client` (forcing HTTP/1 ALPN and supporting `handler:`, `endpoint_options:`, `proxy_ssl_context:`, an optional block, and HTTP/HTTPS proxy tunneling via `MixinBot::API::Blaze::HttpConnectEndpoint`), with `API#blaze_async` kept as an alias. The `API#blaze_send_*` helpers wrap `write_ws_message` payloads in `Protocol::WebSocket::BinaryMessage`, call `#write`, and call `#flush` when supported instead of Faye's `#send`. `API#authorization_data` runs inside `Sync` with `blaze` instead of `EM.run` and no longer stores state on instance variables. `MixinBot::Blaze::Reactor` defaults to `api.blaze` and flushes after outbound frames and keepalive pings.

  Migration: replace `EM.run` / `start_blaze_connect` loops with `MixinBot::Blaze::Reactor` or `api.blaze` inside an `Async` block (see `examples/blaze.rb`), and pass an `Async::WebSocket::Connection` (implementing `#write` / `#flush`) to `blaze_send_*`.

- **BREAKING: Minimal core runtime dependencies and opt-in integrations (#313, #314).** Reduced `mixin_bot.gemspec` runtime dependencies from 15 direct / 70 transitive gems to 3 direct gems (`bigdecimal`, `blake3-rb`, `rbnacl` plus transitive `ffi`). `require 'mixin_bot'` no longer loads `activesupport`, `faraday`, `jose`, `thor`, `sha3`, `awesome_print`, `cli-ui`, `eth`, `async`, `base64`, or `logger`. CLI is decoupled at `require 'mixin_bot/cli'`, and Blaze (`require 'mixin_bot/blaze'`) and MVM (`require 'mixin_bot/mvm'`) are opt-in with actionable `LoadError` messages. `MixinBot.retryable?` now checks `MixinBot::NetworkError` subclasses instead of `Faraday::*`.

  Migration: add `gem 'async-websocket', '~> 0.30'` if using Blaze or `authorize_code`, and `gem 'eth', '>= 0.5.17', '< 0.6'` with `require 'mixin_bot/mvm'` if using MVM. Require `mixin_bot/cli` explicitly if embedding the CLI in Ruby.

- **Architecture, JWT/crypto, and CLI cleanup (#314, #315).** Replaced `jose` runtime usage with native OpenSSL `RS512`/`OAEP-SHA256`, libsodium `sk_to_curve25519`, `Utils::Scalar`, and `Utils::Ed25519Fallback` (enforcing `OpenSSL::PKey::RSA` in `sign_rs512_jwt`). Eliminated all cross-module SCC cycles across `MixinBot::API`, added a `pack('Q<4')` fast path in `Scalar#to_bytes(256)`, and auto-generated `CLISchema` directly from `CLIRunner` declarations.
- **Encrypted message batch, routing, polling, and codec performance.** Added bounded FIFO caching for validated `MainAddress` public keys, indexed `(category, action)` dispatch in `Blaze::Router`, indexed pending/cursor lookups in `Outputs::MemoryStores`, a fast path for wide fields in `Utils::Cursor#read_int`, faster encrypted message batch processing, and direct `instance_method#owner` lookup in `CLI::Base#api_method_owner`.
- **Documentation overhaul (#316).** Rewrote `README.md` and refreshed `API_COVERAGE.md`, `AGENTS.md`, `llms.txt`, generator `USAGE` files, and the task guides in `docs/agent/`.

### Fixed

- **Shell-free native `mixin` CLI invocation in `MixinBot::API` and `NodeCLI` (#311, #312).** `encode_raw_transaction_native`, `decode_raw_transaction_native`, `command?`, and `NodeCLI` now pass argv elements to `Open3.capture3` instead of interpolating into a shell string, validate JSON/hex inputs (raising `MixinBot::ArgumentError`), and check command exit status. Removed `NodeCLI` `eval()` and load-time `StdoutRouter.enable`, and added `--node` / `MIXIN_NODE_RPC`.
- **Multi-bot isolation and Phase 0 bug fixes (#312).** Removed the `send_raw_transaction` alias that shadowed `API::Rpc#send_raw_transaction`; fixed global-state leaks in `create_collectible_transfer` (now forwarding `spend_key` and verifying Safe transaction requests), `build_inscribe_transaction`, and `verify_pin`; fixed `MixAddress#to_safe_recipient(amount: nil)` `NameError`; stopped mutating caller hashes in `API::EncryptedMessage`; fixed `MVM.nft`/`registry` memoization with params, `MVM::Client` cache key/logger/decoder/timeout, and zero-padded `collection.to_s(16)` in `MVM::Nft#collection_from_contract`; made `Computer` initialize its connection mutex eagerly; and pointed `release.yml` at `pkg/mixin_bot-*.gem`.
- **Safe signer and helper keyword compatibility (#315).** Guarded `spend_key` presence and length in `Safe::TransactionSigner.sign_real` (raising `MixinBot::ArgumentError`), simplified `estimate_storage_cost`, and accepted `asset_id:` and `references:` keywords alongside legacy `_asset_id:` / `_references:` in multisig and storage helpers.
- **`X-Request-Id` header matching JWT `jti` on REST and Blaze requests (#317).** `Client#fetch_get`, `#fetch_post`, and `#fetch_post_array` now accept `request_id:` and send `X-Request-Id` matching the JWT `jti` (extracting `jti` from a caller-provided token or generating a UUID); `API#blaze` sends `X-Request-Id` matching its handshake JWT `jti`; and `API#get_tip_node` forwards `request_id:` through `fetch_get`.
- **Base64 key decoding, RSA shared key, legacy user upgrade, and `update_me` biography (#307).** `Utils::Decoder#decode_key` falls back to strict standard Base64 when URL-safe decoding fails; RSA shared-key derivation uses `config.session_id`; `API#upgrade_legacy_user` uses `rsa_mgf1_md: 'sha256'` and `cipher.padding = 0`; and `API#update_me` supports `biography:`, compacts nil fields, and forwards `access_token:` as a keyword option instead of in the JSON body.
- **Plain message payload field alignment.** `API::Message#base_message_params` sends `data_base64` instead of `data`, matching the Mixin API wire format.

### Removed

- **`faye-websocket` runtime dependency** (along with its transitive `eventmachine`, `websocket-driver`, and `websocket-extensions` gems) and `require 'faye/websocket'` from `lib/mixin_bot.rb`.
- **Dropped core runtime dependencies (#313, #314):** `activesupport`, `faraday`, `faraday-retry`, `faraday-multipart`, `jose`, `thor`, `sha3`, `awesome_print`, `cli-ui`, and `benchmark` (moved `async`, `async-websocket`, `eth`, `jose`, and `benchmark` to development/optional dependencies; removed runtime `base64` and `logger` requires).
- **`API#start_blaze_connect`**, **`MixinBot::API::BlazeAsync`** (consolidated into `MixinBot::API::Blaze`), **`MixinBot::Proxy#faye_options`**, and **`examples/blaze_async.rb`** (`examples/blaze.rb` is now the `async-websocket` example).
- **Dead code (#312, #315).** Removed `CLI#invoke_utils`, 6 unused model subclasses, unused MVM error classes, orphaned `outputs/cursor_model.rb`, unused `CLISchema::MUTATING_COMMANDS`, and duplicate `Rakefile` gem tasks.

## [4.0.0] - 2026-12-15

### Added

- **`MixinBot.utils.oauth_access_token(method, uri, body = '', **kwargs)`** — builds the OAuth access-token JWT with the official `iss`, `aid`, `iat`, `exp`, `jti`, `sig`, `scp` claims (`sig` is the hex SHA-256 of `method + uri + body`; `request_id:` fixes `jti`). `API#sign_oauth_access_token` now delegates to it.
- **Golden alignment tests** — `test/mixin_bot/official_alignment_test.rb` and `test/fixtures/golden/official_alignment.json` pin TIP bodies, decimal normalization, TIP signatures, PIN iterator, OAuth claims, authentication `request_id`, deterministic XIN ghost keys, Safe transaction build/sign bytes, multi-session message decryption, Safe output query parameters and UTXO selection to MixinNetwork/bot-api-go-client v3.27.0 and MixinNetwork/mixin v0.19.11 (cross-checked with @mixin.dev/mixin-node-sdk 7.7.0).

### Changed

- **BREAKING: TIP body and migration helpers now use the official wire format.** `tip_body` and `tip_body_for_raw_transaction_create`, `tip_body_for_withdrawal_create`, `tip_body_for_transfer`, `tip_body_for_phone_number_update`, `tip_body_for_emergency_contact_create`, `tip_body_for_address_add`, `tip_body_for_provisioning_update`, `tip_body_for_ownership_transfer` and `tip_body_for_sequencer_register` now return the raw 32-byte SHA-256 digest (binary String) instead of the plaintext `TIP:...` / `SEQUENCER:REGISTER:...` body; amount and fee arguments are normalized to the official `number.Decimal.Persist()` form before hashing (`"1.2300"` becomes `"1.23"`). `tip_migrate_body` returns the 64-digit hex of `pub || uint64_be(1)` and accepts only a 32-byte key or 64-digit hex; it no longer returns `TIP:MIGRATE:<key>`. `tip_body_for_verify` still returns the 32-digit timestamped string, now computed from exact nanoseconds rather than a float conversion, and `verify_pin`'s TIP branch encrypts that timestamp as the PIN iterator to match Go.

  Migration: treat `tip_body*` results as the digest to pass to TIP signing/verification (do not hash them a second time); if you need the old plaintext, format the `TIP:...` string yourself and hash it once. For `tip_migrate_body`, use the returned hex directly as the TIP public-key payload (`pub + uint64_be(1)`) and drop the `TIP:MIGRATE:` prefix.

- **BREAKING: `safe_outputs` and `build_utxos` follow Go defaults and ordering.** `safe_outputs` defaults `limit` to `250` (was `500`), no longer sends a default `order=ASC` or empty `asset`/`state`/`offset` query parameters, and omits `offset` unless it is positive. `build_utxos` now consumes API order instead of sorting unspent outputs by ascending amount and uses `limit: 250`. This changes the selected UTXO set and can affect higher-level helpers such as `asset_balance` and `collectibles` for accounts with more than 250 unspent outputs.

  Migration: pass `limit: 500`, `order: 'ASC'`, or explicit `asset:`/`state:`/`offset:` to `safe_outputs` when you need the old query; paginate with `offset`/`order` for balances and complete scans rather than relying on the default limit; callers of `build_utxos` that depend on smallest-first selection should sort outputs or pass explicit `utxos:`.

- **BREAKING: deterministic XIN ghost keys now require a spend key when `trace_id` is used.** `generate_xin_ghost_keys`, `MixAddress#request_or_generate_ghost_keys`, `generate_safe_keys`, `request_ghost_recipients_with_trace_id` and the `build_safe_transaction` / `create_safe_transfer` path accept an optional `spend_key:` keyword. For XIN recipients with a `trace_id`, ghost keys now use the official `traceHash`/`seedHash`/`privHash` derivation instead of random bytes; if neither `spend_key:` nor `MixinBot.config.spend_key` is set, generation raises `MixinBot::ArgumentError` (`invalid spend key`) where it previously returned random keys. Calls without `trace_id` keep the previous random behavior.

  Migration: configure `config.spend_key` or pass `spend_key:` wherever XIN ghost keys are generated with a `trace_id`; update persisted/replayed ghost keys or tests that assumed random masks, or omit `trace_id` to retain random generation.

- **BREAKING: OAuth access tokens now carry official claims.** `API#sign_oauth_access_token` emits `iss`, `aid`, `iat`, `exp`, `jti`, `sig`, `scp` instead of the previous `uid`/`sid`-style access-token claims. The old `_authorization_id:` keyword is still accepted as a fallback alongside the new `authorization_id:` keyword, but token consumers must read `iss`/`aid`.

  Migration: update OAuth token verification and claim handling to the official OAuth claim names and verify `sig` against `SHA-256(method + uri + body)`.

- **Compatible additions.** `API#access_token` now accepts an omitted `body`, and `API#sign_authentication_token_with_request_id` accepts the request id either as a fourth positional argument or as `request_id:` (old three-argument calls still work); `request_id` is now used as the JWT `jti` where it was previously ignored. `encrypt_tip_pin` gains optional `iterator:` and `is_spend_private_sum:` keywords and accepts a 32-byte Ed25519 seed, expanded to a signing key, while existing 64-byte signing-key calls keep working. The 6-digit legacy PIN flow is unchanged, and `decrypt_message` still returns padded base64.

## [3.2.0] - 2026-12-10

### Fixed

- **`API#decrypt_message` failures are rescuable as `MixinBot::Error` (#293).** A malformed envelope, a message addressed to another session, and ciphertext failures now raise `MixinBot::DecryptionError` instead of `MixinBot::ArgumentError` or a leaked `OpenSSL::Cipher::CipherError`, and `MixinBot::ArgumentError` itself joined the `MixinBot::Error` hierarchy so the same rescue catches the other framing failures. See the BREAKING entry below.

- **`mixinbot authcode` passes the target app as `app_id`.** The command sent `user_id:`, a keyword `API#authorize_code` does not read, so the authorization request went out without a client id.

### Removed

- **`rake rdoc`.** The RDoc task wrote a second set of HTML pages into `doc/`, the directory `.yardopts` also writes to. `rake yard` (alias `rake doc`) now builds the YARD reference from `.yardopts` alone, and the generated `doc/` and `.yardoc/` are ignored instead of committed. The RDoc option files `.rdoc` and `.document` are gone with the task.

### Changed

- **BREAKING: `MixinBot::ArgumentError` is now a `MixinBot::Error`, and `API#decrypt_message` raises `MixinBot::DecryptionError`.** `ArgumentError` used to subclass `StandardError` directly, outside the hierarchy whose base class is documented as the base for all MixinBot errors, so `rescue MixinBot::Error` missed every local validation and framing failure: the `decrypt_message` header, session-count and recipient-not-found failures, `MixinBot::Utils::Cursor` short reads, `Transaction#decode`, `MVM::Registry.decode_users`, and the `build_safe_transaction` / `sign_safe_transaction` validations. It now subclasses `Error` (still not Ruby's `::ArgumentError` — code rescuing `::ArgumentError` never caught it and still does not). Payload-caused `decrypt_message` failures — malformed header, session count or length, recipient not found, invalid base64, and ciphertext failures including bad wrapped-key padding, a bad GCM tag and an unusable sender point — raise the new `MixinBot::DecryptionError < ArgumentError`, with the underlying `OpenSSL::Cipher::CipherError` / `OpenSSL::BNError` (or `::ArgumentError` for invalid base64 and a short secret) preserved as the exception cause instead of leaking as the raised class. Migration: `rescue MixinBot::DecryptionError` (or `MixinBot::Error`) around message processing — code written against 3.1.0's `rescue MixinBot::ArgumentError` keeps working, since `DecryptionError` subclasses it, but code rescuing `OpenSSL::Cipher::CipherError` or `::ArgumentError` around `decrypt_message` must migrate. These failures are data-driven and not retryable (`MixinBot.retryable?` is false for them): discard the message instead of burning retries on it.

- **BREAKING (shipped in 3.1.0, retained here): `decrypt_message` raises instead of returning `''`, `MixinBot::Transaction::Buffer` is removed, and `require 'mixin_bot'` no longer requires `base58` or `msgpack`.** The `''`-to-raise change shipped in 3.1.0 under "Fixed" without being flagged breaking; it is retained, now with the `DecryptionError` class above. Migration for the return-value change: handle `DecryptionError` where a blank plaintext used to mean "not for this session / undecodable". `Transaction::Buffer` was only the decoder's cursor; use `MixinBot::Utils::Cursor`. The `base58` and `msgpack` gems are no longer runtime dependencies, so code that reached them through `require 'mixin_bot'` must require them itself and, if it relied on the gem pulling them in, add them to its own `Gemfile`.

- **Documentation is split by reader.** `README.md` keeps installation, configuration, the response envelope and an index of guides; the task guides live in `docs/agent/` (`cookbook.md`, `cli.md`, `messaging.md`, `rails.md`) and are indexed by `llms.txt`. `AGENTS.md` is the single contributor and agent guide, and `CLAUDE.md` only imports it.
- **The YARD reference is built from `.yardopts` alone** and no longer documents the generator templates as gem classes. Unresolvable links in YARD comments are fixed, and the `MixinBot::API` overview lists methods that exist.
- **`test/config.yml.example` and `examples/config.yml.example` hold placeholders** instead of a sample keystore. The test template names the keys the live suite reads (`pin`, `spend_key`).
- **The Markdown docs are tested.** `test/mixin_bot/docs_test.rb` fails on a broken link or anchor, an `api.method` or `MixinBot` reference that does not exist, and an unknown `mixinbot` command in a code sample.

## [3.1.0] - 2026-12-06

### Changed

- **Scalar multiplications go through libsodium's `noclamp` functions, and a point the gem produced is not validated twice.** The previous round bound the *clamping* public functions, so every scalar multiplication had to undo the clamping: `a * P` was computed as `clamp(a) * P − 2**254 * P + (a & 7) * P`, two scalar multiplications and a subtraction, and every point was checked with `crypto_core_ed25519_is_valid_point` (a scalar multiplication by L of its own) on top of that. libsodium ≥ 1.0.18 also exports `crypto_scalarmult_ed25519_noclamp` and `crypto_scalarmult_ed25519_base_noclamp`, which take the scalar as it is — every scalar the gem passes is reduced modulo L, so there is nothing to clamp — and which validate their point argument themselves. `MixinBot::Utils::Sodium` now binds those: one scalar multiplication per product, and no separate point check. `ed25519_add` takes an `other_is_valid:` keyword for a point the gem produced itself (`derive_ghost_public_key` passes the output of `ed25519_base_mult` that way), so only the operand that came from outside is checked.

  What the noclamp functions refuse is what `crypto_core_ed25519_is_valid_point` refuses — not canonical, not on the curve, of low order, off the main subgroup — checked on nine such encodings against the previous implementation, plus 40 random scalars and 20 random point/scalar pairs against JOSE. They refuse one more thing, a product that is the identity point, which is what a scalar that is a multiple of L multiplies to; `ed25519_base_mult` and `ed25519_point_mult` return that product themselves (as `(0, 1)`, the encoding JOSE gives it) instead of falling back to the pure-Ruby code. Results are unchanged: the golden fixture recorded from the JOSE implementation still replays, including the inputs libsodium refuses, and the point arithmetic is still cross-checked against JOSE on random inputs.

- **`access_token` signs its Ed25519 JWTs with libsodium** instead of building a `JOSE::JWK`, a `JOSE::JWS` and a `JOSE::JWT` for every request. `MixinBot.utils.ed25519_jwt` writes the same compact JWS byte for byte — JOSE's protected header (`{"alg":"EdDSA","typ":"JWT"}`), the claims sorted by name, and the Ed25519 signature over `header.claims` — and `access_token` keeps the JOSE path for a key libsodium does not sign with and for RSA keys. Pinned against `JOSE::JWT.sign` for the same payload and key.

  Allocations and wall time per call, Ruby 4.0.10 on x86_64 Linux, the minimum of 5 × 300 calls (`bundle exec ruby benchmark/curve_math.rb [path/to/old/lib]`, which gained a `-- libsodium primitives --` section):

  | | before | after |
  |---|---|---|
  | `Sodium.ed25519_base_mult` | 17 allocs, 25.9 µs | 4 allocs, 10.3 µs (−76% / −60%) |
  | `Sodium.ed25519_point_mult` | 31 allocs, 144.5 µs | 4 allocs, 49.5 µs (−87% / −66%) |
  | `Sodium.ed25519_add` | 4 allocs, 52.0 µs | 4 allocs, 52.0 µs |
  | `Sodium.ed25519_add` with `other_is_valid:` | — | 3 allocs, 29.9 µs |
  | `utils.sign` — one input of a Safe transaction | 90 allocs, 45.6 µs | 80 allocs, 29.8 µs (−11% / −35%) |
  | `utils.derive_ghost_public_key` | 80 allocs, 249.9 µs | 50 allocs, 95.6 µs (−38% / −62%) |
  | `access_token` — a JWT, every request | 212 allocs, 49.5 µs | 37 allocs, 17.6 µs (−83% / −64%) |
  | `generate_safe_keys` — 1 XIN recipient | 141 allocs, 276.4 µs | 110 allocs, 117.3 µs (−22% / −58%) |
  | `sign_safe_transaction` — 1 input | 263 allocs, 126.7 µs | 242 allocs, 85.4 µs (−8% / −33%) |

  `encrypt_message`, `decrypt_message`, `Configuration.new`, `generate_shared_key_with_server` and `encrypt_tip_pin` do no point arithmetic of their own and are unchanged. What is left is the floor: one Ed25519 scalar multiplication is about 10 µs for the base point and 50 µs for an arbitrary point in libsodium.

- **Curve arithmetic runs in libsodium instead of JOSE's pure Ruby.** The gem called `JOSE::JWA::Ed25519`, `JOSE::JWA::X25519` and `JOSE::JWA::Edwards25519Point` directly — about 6 ms and 44 000 objects per scalar multiplication, paid by every `Configuration` built from a seed, every encrypted message (once more per session), every input of a Safe signature, every ghost key and every TIP signature. The work now goes through `MixinBot::Utils::Sodium`, bound to libsodium with RbNaCl's FFI setup: `rbnacl` was already a runtime dependency and loaded libsodium on `require`. Results are byte for byte the same — pinned against `test/fixtures/golden/curve_math.json`, recorded from the previous implementation (keypairs, signatures, shared secrets, ghost keys, Safe signatures, three encrypted messages and 231 damaged ones), and the new `MixinBot.utils` wrappers are checked against RbNaCl besides. Inputs libsodium refuses (low-order or non-canonical points, a shared secret of all zeros) still take the JOSE code, which computes or raises exactly as before. Allocations and wall time per call, Ruby 4.0.10 on x86_64 Linux, median of 3 interleaved runs each the minimum of 5 × 200 calls (`bundle exec ruby benchmark/curve_math.rb [path/to/old/lib]`):

  | | before | after |
  |---|---|---|
  | `ed25519_keypair` from a seed | 46 666 allocs, 7.22 ms | 4 allocs, 10.7 µs |
  | `ed25519_sign` | 45 345 allocs, 7.45 ms | 3 allocs, 11.4 µs |
  | `x25519` shared secret | 32 187 allocs, 6.52 ms | 2 allocs, 24.1 µs |
  | `utils.sign` — one input of a Safe transaction | 89 278 allocs, 14.88 ms | 90 allocs, 50.6 µs |
  | `utils.derive_ghost_public_key` | 88 019 allocs, 14.77 ms | 80 allocs, 274.4 µs |
  | `encrypt_message` — 100 B, 1 session | 32 398 allocs, 6.79 ms | 48 allocs, 59.7 µs |
  | `encrypt_message` — 100 B, 3 sessions | 96 838 allocs, 20.33 ms | 98 allocs, 118.6 µs |
  | `decrypt_message` — 100 B, 1 session | 32 254 allocs, 6.61 ms | 46 allocs, 31.5 µs |
  | `Configuration.new` from a seed | 46 814 allocs, 7.88 ms | 14 allocs, 41.4 µs |
  | `generate_shared_key_with_server` | 32 187 allocs, 6.58 ms | 2 allocs, 24.1 µs |
  | `generate_safe_keys` — 1 XIN recipient | 134 405 allocs, 22.11 ms | 141 allocs, 306.8 µs |
  | `sign_safe_transaction` — 1 input | 132 585 allocs, 22.47 ms | 260 allocs, 140.9 µs |
  | `encrypt_tip_pin` (`TIP:VERIFY:`) | 76 185 allocs, 13.48 ms | 32 allocs, 48.1 µs |
  | `ed25519_pk_to_curve25519` (no scalar multiplication) | 150 allocs, 61.2 µs | 2 allocs, 25.7 µs |
  | `access_token` — a JWT, not touched | 215 allocs, 57.7 µs | 212 allocs, 56.8 µs |

  `access_token` is listed for scale only: JOSE signs JWTs through its own RbNaCl backend already. The Edwards point functions need **libsodium >= 1.0.18** (2019); where they are missing, those calls stay on JOSE.

- **`encrypt_message` / `decrypt_message` build and read one binary String** instead of an `Array` of every byte (`bytes.concat(…​.bytes)`, `pack('C*')` on every slice). Valid payloads are unchanged: the three messages in the fixture decrypt the same, and what `encrypt_message` writes now is read by a copy of the previous `decrypt_message`. Two readings change on purpose:
  - The session count is the little-endian `uint16` it was always written as. Its high byte used to be dropped, so a message for 256 or more sessions came back as `''`.
  - A session slot that the payload cuts in two is skipped, instead of raising from inside it. Over the 534 cut points of a three-session message, read for its first and its last session: for the last one the previous code raised `NoMethodError` (80) or `InvalidUuidFormatError` (19) where `''` comes back now; for the first one a cut inside the GCM nonce raised `NoMethodError` (116) where the `ArgumentError` it already raised for 12 such cuts comes back now (`iv must be 12 bytes`). The other 319 outcomes are the same.

- **Addresses are Base58-ed in the gem** (`MixinBot::Utils::Base58`, bitcoin alphabet) rather than by the base58 gem, whose every digit cost a big integer division and a String rebuild: that is where `MainAddress` and `MixAddress` encode and decode spent most of their time. The output is the gem's down to the encoding of the result and its treatment of leading zeros, empty input and all-`1` strings (checked against it on 4 761 values and on random input in the tests), and so are the errors: a byte that is not a Base58 digit still raises Ruby's `ArgumentError`. Along the same lines `MixinBot::UUID`, `MixinBot::MixAddress`, `MixinBot::Invoice` and `MixinBot::InvoiceEntry` no longer copy their options through `with_indifferent_access` (String keys are still accepted), `MixAddress#decode` slices members with `byteslice` instead of `chars.each_slice`, and `UUID#unpacked` interpolates instead of `format`ing. That closes what the previous release note left open — invoice *decode* was dominated by address and UUID parsing. Median of 3 interleaved runs each the minimum of 5 × 10 000 calls (`bundle exec ruby benchmark/binary_codec.rb [path/to/old/lib]`):

  | | before | after |
  |---|---|---|
  | `UUID.new(hex:).packed` | 11 allocs, 2.1 µs | 6 allocs, 0.8 µs (−45% / −61%) |
  | `MainAddress.new(public_key:)` | 777 allocs, 33.0 µs | 48 allocs, 10.5 µs (−94% / −68%) |
  | `MainAddress.new(address:)` | 907 allocs, 47.8 µs | 39 allocs, 9.9 µs (−96% / −79%) |
  | `MixAddress.from_members` — 2 UUIDs | 464 allocs, 28.7 µs | 54 allocs, 10.4 µs (−88% / −64%) |
  | `MixAddress.parse` — 2 UUIDs | 534 allocs, 39.1 µs | 57 allocs, 12.6 µs (−89% / −68%) |
  | `MixAddress.parse` — 1 XIN | 1 811 allocs, 90.7 µs | 94 allocs, 23.4 µs (−95% / −74%) |
  | invoice encode — 2 entries | 89 allocs, 21.3 µs | 67 allocs, 12.5 µs (−25% / −41%) |
  | invoice decode — 2 entries | 600 allocs, 58.7 µs | 145 allocs, 27.5 µs (−76% / −53%) |

  Of 807 recorded calls to these classes — every kind of member list and address, payloads of every length around the header, invoices cut and garbled at every byte, wrong types — 800 give the same result or raise the same error; the others are the blank member and the short payload below, and a `NoMethodError` message for an `Integer` given as hex.

- **`MVM::Registry` reads and writes binary Strings.** `users_from_contract` went through `Array#shift` and `pack('C*')` and `contract_from_multisig` built an `Array` of every byte; both now go through `MixinBot::Utils::Cursor` and `MixinBot.utils.pack_uint16`, in `MVM::Registry.decode_users` and `MVM::Registry.multisig_id`. Well-formed payloads give the same group and the same id (`test/fixtures/golden/mvm_registry.json`); a truncated one raises `MixinBot::ArgumentError` (`not enough bytes: …`) where the previous code raised `NoMethodError` or `InvalidUuidFormatError` — or returned a group without a threshold (below).

- **Binary codecs build and read binary Strings instead of Arrays of Integers.** `MixinBot::Transaction::Encoder`/`Decoder`, `MixinBot::Nfo` and `MixinBot::Invoice` collected every byte as an `Integer` in an `Array` (one `pack('C*')` at the end) and decoded through `raw.bytes` plus `Array#shift(n)` — a memmove of the unconsumed tail per field. They now append to one ASCII-8BIT String buffer (`MixinBot.utils.pack_*` + `<<`) and read through the new `MixinBot::Utils::Cursor` (`byteslice`/`getbyte`). Wire bytes and decoded values are unchanged: pinned against fixtures captured from the previous codec (`test/fixtures/transactions/golden_encodes.json`) and the existing NFO / invoice goldens. Allocations and wall time per call, Ruby 4.0.10 on x86_64 Linux, median of 3 interleaved runs each the minimum of 5 × 10 000 calls (`bundle exec ruby benchmark/binary_codec.rb [path/to/old/lib]`):

  | | before | after |
  |---|---|---|
  | raw transaction encode — 4 inputs / 2 outputs | 100 allocs, 22.2 µs | 58 allocs, 12.7 µs (−42% / −43%) |
  | raw transaction encode — 4 signatures | 144 allocs, 35.2 µs | 82 allocs, 18.5 µs (−43% / −47%) |
  | raw transaction decode — 4 signatures | 189 allocs, 44.1 µs | 96 allocs, 21.7 µs (−49% / −51%) |
  | `utils.encode_raw_transaction` | 118 allocs, 35.0 µs | 76 allocs, 23.9 µs (−36% / −32%) |
  | `utils.decode_raw_transaction` | 191 allocs, 44.6 µs | 98 allocs, 23.2 µs (−49% / −48%) |
  | NFO `mint_memo` | 51 allocs, 8.8 µs | 39 allocs, 6.0 µs (−24% / −31%) |
  | NFO `decode` | 58 allocs, 8.9 µs | 47 allocs, 7.5 µs (−19% / −16%) |
  | invoice encode — 2 entries | 117 allocs, 24.4 µs | 89 allocs, 18.1 µs (−24% / −26%) |

  Every safe transfer encodes a raw transaction twice and decodes it once (`build_safe_transaction` → `sign_safe_transaction`), so the codec cost of a transfer drops from about 115 µs to 70 µs. Invoice *decode* is dominated by address / UUID parsing and barely moves (−6%).

- **`MixinBot.utils.encode_uint16/32/64` and `encode_int` keep their Array contract** (same bytes, same `MixinBot::ArgumentError` for non-Integers) and are now `pack_uint16/32/64(int).bytes` / `pack_int(int).bytes`. They are big-endian on every host; the previous `[int].pack('S*').bytes.reverse` only came out big-endian on little-endian hosts. `encode_int` allocates one more object but is ~35% faster.

- **Cut-short input raises instead of decoding short values.** The new readers are bounds-checked, so malformed payloads fail at the field that is missing rather than wherever a `nil` happened to land:
  - `MixinBot::Transaction#decode` / `MixinBot.utils.decode_raw_transaction`: a raw that ends before every field is read raises `MixinBot::ArgumentError` (`not enough bytes: need N at P, have M`). Of the 808 prefixes of a signed raw transaction, the previous decoder raised `NoMethodError` for 663, raised `ArgumentError` for 36, and **returned a transaction with missing or truncated signatures for 109**. A raw that announces signatures but ends right after the signature count is now rejected too. Bytes after the signatures are still ignored.
  - `MixinBot::Nfo#decode`: a memo that ends before every field is read raises `InvalidNfoFormatError` (`truncated NFO memo: …`); it used to raise `TypeError`.
  - `MixinBot::Invoice#decode`: a payload that passes the checksum but is cut inside an entry raises `InvalidInvoiceFormatError` (`invalid invoice payload: …`). Of 294 such cut points in a two-entry invoice, the previous decoder returned a wrong invoice for **210** and raised `InvalidInvoiceFormatError`, `InvalidUuidFormatError` or `NoMethodError` for the rest. Any other `MixinBot::ArgumentError` raised while reading the payload is reported the same way. An invoice may still end right after the entry count or between entries.

- **`MixinBot::Transaction::Buffer` is removed.** The Array-backed decode cursor was only used by the decoder; `MixinBot::Utils::Cursor` replaces it.

### Removed

- **`bcrypt`** and **`msgpack`** are no longer runtime dependencies: nothing in the gem, its tests or its examples refers to `BCrypt` or `MessagePack`. `require 'msgpack'` is gone from `lib/mixin_bot.rb` with them.
- **`base58`** is no longer a runtime dependency. `MixinBot::Utils::Base58` replaced it, and `require 'base58'` is gone from `lib/mixin_bot.rb`; it stays in the `Gemfile` as the oracle `test/mixin_bot/utils/test_base58.rb` and `benchmark/binary_codec.rb` check the gem's own implementation against. Code that reached the `base58` gem through `require 'mixin_bot'` has to require it itself.
- **`simplecov`** is gone from the `Gemfile`; nothing required it.

  `benchmark` and `cli-ui` stay: activesupport 7's `core_ext/benchmark` requires the former (and it is not a default gem on Ruby 4), and `MixinBot::CLI` / `MixinBot::NodeCLI` use `CLI::UI`.

### Added

- **`MixinBot.utils.ed25519_keypair(seed)` / `ed25519_sign(message, signing_key)` / `ed25519_pk_to_curve25519(public_key)` / `x25519(scalar, point)`** — Ed25519 and Curve25519 primitives through libsodium, the calls the gem itself was making on `JOSE::JWA`. Results are what JOSE returns; an argument JOSE rejects raises what JOSE raises (`ArgumentError` for a key of the wrong size, `OpenSSL::BNError` for a point of small order).

- `benchmark/curve_math.rb` — the benchmark behind the first table.

- `benchmark/binary_codec.rb` has an Address section — the benchmark behind the address table above.

- **`MVM::Registry.decode_users(payload)` / `MVM::Registry.multisig_id(user_ids, threshold)`** — the codec behind `users_from_contract` and `contract_from_multisig`.

- **`MixinBot.utils.pack_uint16` / `pack_uint32` / `pack_uint64` / `pack_int`** — the `encode_uint16/32/64` and `encode_int` layouts as binary Strings (big-endian; `pack_int` is minimal, no leading zero bytes), ready to append with `<<`.
- **`MixinBot.utils.unpack_uint16` / `unpack_uint32` / `unpack_uint64` / `unpack_int`** — the same layouts read from a binary String.
- **`MixinBot::Utils::Cursor`** — forward-only reader over a binary String: `read`, `read_uint8/16/32/64`, `read_int`, `peek`, `size`, `empty?`, `pos`. Every reader except `peek` raises `MixinBot::ArgumentError` when the input is cut short, and leaves the cursor where it was.
- **`MixinBot::InvoiceEntry#encode_to(buffer)`** — appends the entry's wire bytes to a binary buffer; `#encode` still returns an Array of bytes.
- **`MixinBot::Transaction::MAGIC_BINARY` / `NULL_BINARY`** — binary String forms of `MAGIC` / `NULL_BYTES`.
- `benchmark/binary_codec.rb` — the codec benchmark behind the table above.

### Fixed

- Align Safe v5 with the official Mixin SDKs and Kernel: XIN masks and ghost keys derive from the same scalar, amounts stay exact through signing, and v5 withdrawals, deposits, mints, aggregate masks and transaction IDs use the Kernel wire format. The older transaction layouts remain available by version. Object storage uses the official recipient and its paid limit, subject to the Kernel's complete transaction size limit.
- Preserve MIX member order, validate address layouts, write MIN invoice amounts with eight decimal places, and encode NFO token zero with an empty magnitude. Previously emitted noncanonical invoice amount strings still decode.
- Encode PIN/TIP timestamps and iterators as separate little-endian uint64 fields. Validate encrypted-message framing and wrapped-key padding. `decrypt_message` now raises `MixinBot::ArgumentError` for a malformed envelope or a message addressed to another session instead of returning an empty string.
- Verify a single Safe transaction with one HTTP POST. Reuse the transaction hash and input public key while signing, and perform fixed sender-key and padding preparation once per encrypted message.

- **`MixinBot::MixAddress` wrote an address whose member count no member list matched for a blank UUID member.** `MixAddress.new(members: ['', uuid], threshold: 1)` returned an address for two members with one member's bytes in it. It raises `MixinBot::ArgumentError` (`invalid member: blank UUID`) now.
- **`MixinBot::MixAddress.new(payload:)` with a payload shorter than its three header bytes** raised `NoMethodError`; it raises the `invalid address, …` `MixinBot::ArgumentError` the code has for it.

- **`MVM::Registry.users_from_contract` returned a group with `threshold: nil` for a payload that ends after its members.** It raises `MixinBot::ArgumentError` now.
- **`MVM::Registry.contract_from_multisig` hashed whatever it was given**: a user id that is not 32 hex digits (`'abc'`, `''`) produced an id, a lookup that could only miss. It raises `InvalidUuidFormatError` (`ArgumentError` for a blank one) now.

- **Decoding a raw transaction with deposit or mint inputs raised `NoMethodError`** (`Array#unpack1`: the old cursor returned an Array where the decoder expected a String). Those inputs now decode.
- **`MixinBot.utils.encode_int` never returned on a negative Integer** (it looped until the process ran out of memory). It now raises `MixinBot::ArgumentError`.
- **`MixinBot.utils.decode_key` no longer misclassifies base64 keys.** Three heuristics fought valid input: (1) the unanchored `/\d{6}/` sniff — meant to pass six-digit PINs through untouched — matched digit runs anywhere, so roughly 1 in 2,000 base64url-encoded 32-byte keys was handed back as text and only failed later with `OpenSSL::PKey::PKeyError` in `access_token`; the test is now anchored (`/\A\d{6}\z/`) so PIN handling is unchanged but keys with embedded digit runs decode. (2) With base64 0.3.0's strict decoder, any whitespace inside a base64 key (stray spaces, line wrapping in hand-copied keystores) raised `ArgumentError: invalid base64`; all text formats (hex, base64, RSA PEM, PIN) are now sniffed and decoded against a whitespace-stripped copy — keys with characters outside the base64 alphabet still raise — while the raw-binary pass-through keeps checking the original string's `size % 32`. (3) The RSA header test was line-anchored (`^`), so text before `-----BEGIN RSA PRIVATE KEY-----` kept the whole string undecoded; a key now must start with the header (whitespace around it forgiven), and a key that contains the header but is preceded by other text raises `ArgumentError` instead of being returned undecoded. The escaped-newline normalisation is unchanged.

## [3.0.3] - 2026-11-20

### Changed

- **Default JWT `exp_in` lowered from 600s to 300s (5 minutes).** The Mixin API now rejects tokens whose validity exceeds 5 minutes (parity: bot-api-go-client `jwtValidDuration = 5 * time.Minute`, bot-api-nodejs-client `exp = iat + 300`). The new default applies to every token-signing path — `MixinBot.utils.access_token`, `Client#get`/`post`/`fetch_get`/`fetch_post`/`fetch_post_array`, `API#access_token`, `API#sign_oauth_access_token`, and `API#fetch_user_sessions`. Explicit `exp_in:` arguments are still honored; only callers relying on the implicit 600s default are affected. Tokens are minted per request, so no behavior changes beyond the shorter validity window.

### Fixed

- **`MixinBot.utils.unique_uuid` now honors its documented order-independence.** The variadic method called `uuids.sort` but discarded the result (`Array#sort` returns a new array without mutating), so calls with 3+ UUIDs produced different IDs depending on argument order. It now sorts before folding. Two-argument calls and all in-gem callers (conversation IDs, group conversation IDs) are unchanged; only direct callers passing 3+ UUIDs in non-sorted order see a different derived ID. The 3-argument golden test value and its order-independence assertions are updated accordingly.

## [3.0.2] - 2026-09-24

### Added

- **`MixinBot::API#update_app_security`** — `POST /apps/:id/security`, the endpoint that persists an app's `allowed_ips` and `resource_patterns`. The generic `update_app` endpoint silently ignores both fields, so code that tried to manage the resource-pattern whitelist through it was a no-op.

## [3.0.1] - 2026-09-19

### Fixed

- **Blaze reconnect backoff no longer resets on short-lived connections.** `Reactor::STABLE_PERIOD` (the lifetime a connection needs for the backoff to reset) was exactly `MAX_BACKOFF` (30s), so any failure mode that closes sessions at a ~30s lifetime (e.g. a gateway throttling abusive reconnect patterns) read as "stable" on every cycle — the backoff pinned at the initial 1s and the reactor reconnected hot indefinitely, which is itself the abuse pattern that triggers such throttling. `STABLE_PERIOD` is now 120s (well above every single backoff step) and `MAX_BACKOFF` grows the ceiling to 300s so a sustained failure mode backs off hard while a single transient blip still reconnects in ~1s.

## [3.0.0] - 2026-09-15

### Added

- **Puma plugin hosting the Blaze connection** (`plugin :mixin_blaze`) — Solid Queue-style in-process hosting, removing the standalone Blaze deployment artifact. Dual run modes via the `mixin_blaze_mode` Puma DSL option: `:fork` (default) forks a dedicated Blaze child on `on_booted` with a monitor thread that stops Puma if the child dies, terminated on `on_stopped`/`on_restart`; `:async` runs the reactor on a Puma background thread in-process. Handler resolution comes from `MixinBot` configuration (resolved lazily after app boot) with an explicit ack policy (on-receipt vs after-handler); Puma 6/7 lifecycle-event compatibility; cluster mode requires `preload_app!` and fails loudly without it. Puma remains a host-app concern — no new gem dependency.
- **`MixinBot::Blaze::Reactor`** — reusable Blaze loop (connect, keepalive ping, read → handler → ack, reconnect with backoff) wrapping `API#blaze_async`; extracted from `examples/blaze_async.rb` so the plugin shell stays thin and the loop is unit-testable offline.

### Changed

- **Breaking**: Ruby >= 4.0 is now required — `required_ruby_version` bumped from `>= 3.2.0` to `>= 4.0.0`. The CI matrix, RuboCop target, and Release workflow all run Ruby 4.0; the dev-only `parallel` version pin (kept for the old Ruby 3.2 floor) was dropped.

## [2.6.0] - 2026-09-07

### Added

- **`API#blaze_async`** — fiber-based sibling of `blaze`: returns a connected `async-websocket` client (same `wss://<blaze_host>/` URL, `Mixin-Blaze-1` subprotocol, Bearer JWT, User-Agent, and shared frame codec) for hosts driving Blaze outside EventMachine. `handler:` is yield-through for caller-supplied `Async::WebSocket::Connection` subclasses; `endpoint_options:` forwards to `Async::HTTP::Endpoint.parse`. Forces the HTTP/1 upgrade path via ALPN. Caller-side wire notes: send `write_ws_message` byte arrays as `BinaryMessage.new(ary.pack('C*'))`, feed `message.to_str` into `ws_message`, and own the keepalive ping (server pings are auto-replied).

## [2.5.0] - 2026-09-03

### Added

- **Upstream SDK parity (2026 Go/Node releases)** — closes gaps with `bot-api-go-client` v3.25.3 and `bot-api-nodejs-client` v7.5.6.
- **`API#safe_fees`** (`read_safe_fees` alias) — `GET /safe/fees` global Safe fee schedule.
- **`API#post_encrypted_messages`** — encrypt-and-send pipeline (`POST /encrypted_messages`) with one-shot retry on expired recipient sessions, per-message `SUCCESS`/`FAILED` state, and a pluggable session cache.
- **`MixinBot::SessionStore`** — in-memory `MapSessionStore` equivalent; pass any object answering `fetch(user_id)` / `store(user_id, sessions)` as `session_store:` (storing `nil` evicts).
- **`MixinBot::CacheStoreAdapter`** — wraps any `ActiveSupport::Cache`-style store (`Rails.cache` with Redis/Memcached/solid_cache, or a hand-rolled read/write/delete object) so encrypted-message sessions can be cached across processes with `expires_in:` TTLs.
- **`MixinBot::Configuration#http_timeout`** — opt-in Faraday request timeout in seconds (nil keeps the default).
- **`silent:` flag** on REST `send_message` and encrypted REST sends, matching Go `MessageRequest.Silent`.
- **Chain registry** — HyperEVM, X Layer, Robinhood, and Pearl chain ids, plus a corrected Sui id. `CHAIN_STABLECOIN_ASSET_IDS` map and `API#stablecoin_asset_ids(chain_id)`; per-chain `USDT_*` / `USDC_*` constants.
- **`MixinBot.utils.format_units` / `#parse_units`** — decimal-safe unit conversion (Node `utils/amount` parity, no `Kernel#Integer` octal/hex surprises).
- **`MixinBot.utils.oauth_code_challenge`** — PKCE S256 code challenge (RFC 7636).
- **OAuth PKCE support** — `oauth_token(code, code_verifier:)` and `authorize_code(scope:, code_verifier:)` exchange and emit PKCE authorizations.
- **`blaze_send_app_card(cover_url:, actions:)`** — APP_CARD parity with the Node SDK.

### Changed

- **`API#post_encrypted_messages`** — encrypted-message checksum now reuses `MixinBot.utils.generate_user_checksum` (the dead MD5 line in `encrypt_message` is gone).
- **Encrypted-message session store** — default store lives on the API instance so caching persists across calls per process; expired sessions are evicted via `store(id, nil)` (Go `store.Delete` parity).
- **`MixinBot::Utils` CLI introspection** — `mixinbot utils list` / `utils call` now surface methods extended from submodules (`Address`, `Amount`, `Crypto`, …).
- **`API::Auth`** — `authorize_code` accepts `String` scopes; `REFRESH_OAUTH_CODE` payload is built from an `oauth_code_params` helper; the dead `@_app_id` ivar is gone.

### Fixed

- **`API#post_encrypted_messages`** — non-String `data` is JSON-encoded (was Ruby `inspect` output); the `silent` flag is honored on all encrypted REST sends; sessions stores that raise or return non-arrays are tolerated (Go `err == nil` semantics); symbol-keyed sessions are normalized; per-message responses are merged across the retry so every message's final state is returned; duplicate `message_id`s are rejected; malformed `/encrypted_messages` payloads raise meaningful errors; kwargs are strictly `access_token` / `exp_in` / `scp`.
- **`MixinBot::Client`** — `Configuration#api_host` and `#debug` are now applied correctly even when the client is initialized with a different `config` (no more stale Faraday URL when reassigning config).
- **Encrypted-message test harness** — shared guarded WebMock setup in `test_helper.rb` so `LIVE=1` runs and per-file `setup` methods reset state consistently; encrypted-message stub helpers extracted for reuse.

## [2.4.1] - 2026-08-08

### Fixed

- **CLI keystore path** — `File.expand_path` is now applied to the `--keystore` / `-k` value so `~` (and other relative paths) resolve correctly before `File.file?`. Previously `mixinbot` would treat the literal `~/...` string as JSON content and report "failed to parse keystore JSON".

## [2.4.0] - 2026-07-20

### Added

- **Blaze WebSocket User-Agent** — the client now sends a `User-Agent` header on Blaze WebSocket connections.

### Changed

- **`sha3` dependency** — upgraded from `~> 1.0` to `~> 2.2` (sha3 2.x renames `SHA3::Digest::SHA256` to `SHA3::Digest::SHA3_256`; hash output is unchanged).

### Fixed

- **Payment URL formatting** — `safe_pay_url` now formats amounts without scientific notation for very small or large values.

### Performance

- **Encoder allocations** — replaced `Array` splat patterns with `Array#concat` in `Transaction::Encoder`, `Nfo`, `InvoiceEntry`, `EncryptedMessage`, and `MVM::Registry` to avoid O(n²) reallocation.
- **Bytes pack caching** — cached `bytes.pack` results in transaction encoders to reduce duplicate allocations.

## [2.3.0] - 2026-05-27

### Added

- **`MixinBot::APIError`** — structured base for API failures with `code`, `description`, `request_id`, `extra`, and helpers `retryable?`, `throttle?`, `client_error?`.
- **Typed API errors** — `RateLimitError`, `ValidationError`, `ConflictError`, `TransferError`, `TransientError`, `AppUpdateRequiredError`, `InvalidAddressFormatError`, `ServerError`.
- **`MixinBot.retryable?(error)`** — canonical retry policy for network timeouts, server errors (500+), and transient codes (10104, 10105).
- **CLI** — structured error kind `rate_limit`; API errors in JSON output include `code`, `request_id`, and `throttle` when available.
- **`test/mixin_bot/client/test_error_mapper.rb`** — unit tests for full official error-code catalog, legacy codes, HTTP fallbacks, and retry/throttle semantics.

### Changed

- **BREAKING: Error code mapping** — aligned to [Mixin API error codes](https://developers.mixin.one/docs/api/error-codes). Code `429` raises `RateLimitError` (not `ForbiddenError`). Codes `10002` and `20116` raise `ValidationError` and `ConflictError` respectively. `ForbiddenError` is reserved for code `403`.
- **`Monitor.check_retryable_error`** — delegates to `MixinBot.retryable?` (no longer retries on `"insufficient"` message substrings).
- **`Client#parse_response!`** — HTTP status fallback for 401/403/429/5xx when JSON `error` is absent (CDN/proxy edge cases).

### Migration

- Rescue rate limits explicitly: `rescue MixinBot::RateLimitError` (or check `error.throttle?`).
- Replace string-based retry heuristics with `MixinBot.retryable?(error)`.
- If you rescued `ForbiddenError` expecting throttling, update to handle `RateLimitError` separately.

## [2.2.2] - 2026-05-24

### Fixed

- **Safe transfer raw encoding** — version 5 transactions now always encode and decode the references count (including `0000` when empty), matching the Mixin kernel and official Go/TS SDKs. Fixes `/safe/transaction/requests` rejection after the v2 transaction encoder refactor.

## [2.2.1] - 2026-05-24

### Changed

- **Billing preflight `increment`** — `ensure_app_billing_credit!` accepts an `increment` parameter (default `0`) instead of reading `app_properties.price`. `create_user` / `create_safe_user` default to `0.5` per billed user; pass `increment: 0` for free-tier headroom.

## [2.2.0] - 2026-05-24

### Added

- **`MixinBot::API#create_user` billing preflight** — verifies app billing headroom (`credit > cost + next user fee`) via `app_billing` and `app_properties` before `POST /users`. Raises `InsufficientAppBillingError` by default; pass `force: true` to skip. `create_safe_user` forwards `force:` to `create_user`.
- **`MixinBot::InsufficientAppBillingError`** — structured fields: `app_id`, `credit`, `cost`, `increment`.
- **CLI** — `mixinbot call create_user ... --force` skips billing preflight; billing failures map to structured error kind `billing`.

## [2.1.0] - 2026-05-24

### Added

- **Node SDK REST parity** with [bot-api-nodejs-client](https://github.com/MixinNetwork/bot-api-nodejs-client): Circle API (`API::Circle`), `external_proxy`, extended App CRUD/Safe registration, OAuth `authorizations` / `revoke_authorization`, user `blocking_users` / `rotate_user_code` / `user_logs`, conversation mute/disappear, HTTP message acknowledgements and additional send helpers, `create_scheme`, `safe_withdraw_addresses`, and query params on `pending_safe_deposits`.
- **API_COVERAGE.md** Node SDK section mapping TS symbols to Ruby methods.

## [2.0.1] - 2026-05-24

### Fixed

- **`StringIO.new`** — use keyword `contents:` for Ruby 4 compatibility (`lib/mixin_bot/api/message.rb`).

### Changed

- Release workflow creates a GitHub Release with notes from `CHANGELOG.md` when publishing version tags.

## [2.0.0] - 2026-05-16

### Added

- `MixinBot.utils.hash_members` (Go `HashMembers`) for sorted member hashing; used by `safe_outputs` and legacy output/collectible helpers.
- `MixinBot::API#tip_or_legacy_pin_payload` and adoption across legacy PIN/TIP call sites.
- Offline WebMock harness (`test/support/mixin_api_stubs.rb`), deterministic `OfflineConfig`, and `rake test_live` (runs `test` with `LIVE=1`).
- Golden-vector fixtures under `test/fixtures/golden/` and transaction hex under `test/fixtures/transactions/`.

### Changed

- **HTTP responses** — `MixinBot::Client` returns `MixinBot::Models::ApiEnvelope` (no `merge!` of `data` into the top level). One-liners such as `#me` still return the inner `data` hash where that was the historical contract.
- **`MixinBot::API#build_safe_transaction`** — derives the mixin asset hash from each UTXO’s `asset_id` when `asset` is absent (matches API output shapes).
- **`MixinBot::Transaction#decode`** — reads the `references` section only when `references` is non-empty, matching encode behavior (fixes Safe tx round-trips).

### Deprecated

- All `Legacy*` API modules emit `MixinBot.deprecator` warnings (silenced in the default test suite). Migrate to Safe APIs (`create_safe_transfer`, `build_safe_transaction`, `safe_outputs`, inscriptions, etc.).

### Fixed

- **Ruby 4.0** — declare the `benchmark` gem (stdlib is no longer auto-loaded), bump **`eth` ≥ 0.5.17** (compatible `openssl` stack), add **`rdoc`** for `rake`/YARD, replace **`CGI.parse`** in offline stubs with **`URI.decode_www_form`**, and run CI on **4.0**.

## [1.5.0] - 2026-05-15

### Changed (breaking)

- **`MixinBot::API#safe_register`** — renamed the misleading first positional
  parameter `pin` to `spend_key` and removed the previously unusable
  `spend_key:` keyword argument. The method now takes a single argument:
  the user's spend Ed25519 private key, accepted as raw bytes, hex, or a
  Base64-encoded string. All in-tree call sites already used it positionally,
  so most consumers will not need changes.

  Migration:

  ```ruby
  # before
  api.safe_register(spend_key_hex)                       # already worked
  api.safe_register(pin, spend_key: spend_key_bytes)     # never worked correctly

  # after
  api.safe_register(spend_key_hex)
  api.safe_register(spend_key_bytes)
  ```

### Fixed

- **`MixinBot::API#create_safe_user`** — the per-instance `@__retry__`
  counter leaked across calls and was not thread-safe. Replaced with a
  local variable inside a private `with_safe_register_retries` helper.
- **`MixinBot::API#migrate_to_safe`** — fixed a long-standing bug where
  `safe_register pin, spend_key` raised `ArgumentError` (positional vs.
  keyword mismatch) and additionally passed the TIP public key hex as the
  signing key. Now correctly calls `safe_register(spend_key_hex)`.
- **`MixinBot::API#safe_register`** — would crash inside
  `JOSE::JWA::Ed25519.sign` when callers passed a 32-byte seed. Now
  derives a normalized 64-byte signing key from the keypair before
  encrypting the TIP PIN.

### Improved

- The Safe-network registration retry now rescues only transient
  `MixinBot::PinError` / `MixinBot::ResponseError` (e.g. server-side TIP
  PIN propagation lag), instead of swallowing every `MixinBot::Error`
  including `UnauthorizedError`, `NotFoundError`, etc.
- Added module-level constants for retry limits and propagation delay:
  `SAFE_REGISTER_MAX_RETRIES`, `SAFE_REGISTER_RETRY_BASE_DELAY`,
  `TIP_PIN_PROPAGATION_DELAY`.
- Added input validation: `safe_register` now raises `ArgumentError` when
  the spend key cannot be decoded into at least 32 bytes.
- Added YARD documentation for `create_user`, `create_safe_user`,
  `safe_register`, and `migrate_to_safe`, matching the style used in
  `MixinBot::API::Me`.
- Added a `# NOTE:` comment in `safe_register` clarifying that the Go
  SDK's `crypto.Sha256Hash` is misleadingly named — it actually computes
  SHA3-256, so `SHA3::Digest::SHA256` is the correct Ruby match.

## [1.4.0] - prior

See `CHANGES_SUMMARY.md` for the documentation overhaul that preceded this
changelog.

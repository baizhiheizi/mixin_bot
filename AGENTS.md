# MixinBot contributor guide

MixinBot is a Ruby 4.0+ SDK and `mixinbot` CLI for Mixin Network. Treat the checked-out source and tests as the source of truth for signatures and behavior. [API_COVERAGE.md](API_COVERAGE.md) maps upstream Go and Node SDK features to Ruby methods. `CLAUDE.md` imports this file.

## Commands

```sh
bundle install
bundle exec rake                               # offline tests, then RuboCop
bundle exec rake test                          # offline tests only
bundle exec rake rubocop                       # rake rubocop:autocorrect applies safe fixes
bundle exec rake mixin_bot:api_coverage        # fails if API_COVERAGE.md has a `missing` row
bundle exec rake doc                           # YARD reference in doc/ (options in .yardopts)
```

- **One test:** `bundle exec ruby -Itest -Ilib test/mixin_bot/api/test_transfer.rb -n test_name`.
- **Live network:** `bundle exec rake test_live` sets `LIVE=1` and reads `test/config.yml` (copy [the template](test/config.yml.example)). It sends real requests, including transfers. Offline is the default; never commit a real `config.yml` or keystore.
- **Benchmarks:** `bundle exec ruby benchmark/binary_codec.rb [path/to/other/lib]`, `bundle exec ruby benchmark/curve_math.rb [path/to/other/lib]`, and `bundle exec ruby benchmark/batches.rb [path/to/other/lib]` report allocations and time per call, optionally against another checkout.

Tests use Minitest with WebMock. `test/support/mixin_api_stubs.rb` dispatches every `api.mixin.one` request to domain modules under `test/support/stubs/`, so add a route there for a new endpoint. Offline mode installs a stub via `MixinBot::Safe::TransactionSigner.default_signer`; the real signer stays reachable as `SIGN_SAFE_TRANSACTION` (see `test/mixin_bot/golden_curve_math_test.rb`). `test/mvm/` is outside the default suite.

## Code map

| Area | Start here | Tests |
| --- | --- | --- |
| REST and authentication | [API composition](lib/mixin_bot/api.rb), `lib/mixin_bot/api/`, [configuration](lib/mixin_bot/configuration.rb), [HTTP client](lib/mixin_bot/client.rb), [HTTP transport](lib/mixin_bot/http/transport.rb) | `test/mixin_bot/api/`, `test/mixin_bot/client/` |
| Safe pipeline and PIN/message ciphers | `lib/mixin_bot/safe/`, [PIN cipher](lib/mixin_bot/pin/cipher.rb), [encrypted message cipher](lib/mixin_bot/encrypted_message/cipher.rb) | `test/mixin_bot/api/`, `test/fixtures/transactions/` |
| CLI | [bin/mixinbot](bin/mixinbot), [commands](lib/mixin_bot/cli.rb), [runner](lib/mixin_bot/cli/runner.rb), `lib/mixin_bot/cli/` | `test/mixin_bot/cli/` |
| Transactions, codecs, crypto | `lib/mixin_bot/transaction/`, `lib/mixin_bot/crypto/`, `lib/mixin_bot/utils/`, [address](lib/mixin_bot/address.rb), [invoice](lib/mixin_bot/invoice.rb), [NFO](lib/mixin_bot/nfo.rb) | `test/mixin_bot/utils/`, `test/fixtures/golden/`, `test/fixtures/transactions/` |
| Blaze and Puma (opt-in) | [entry point](lib/mixin_bot/blaze.rb), [Async API](lib/mixin_bot/api/blaze.rb), [reactor](lib/mixin_bot/blaze/reactor.rb), [router](lib/mixin_bot/blaze/router.rb), [Puma plugin](lib/puma/plugin/mixin_blaze.rb) | `test/mixin_bot/blaze/`, `test/mixin_bot/api/test_blaze.rb` |
| Rails integration (opt-in) | [entry point](lib/mixin_bot/rails.rb), [generators](lib/generators/mixin_bot/), [guide](docs/agent/rails.md) | `test/generators/`, `test/mixin_bot/{rails,outputs,transfers,notifications}/` |
| Mixin Computer and MVM (opt-in) | [Computer client](lib/mixin_bot/computer.rb), [entry point](lib/mixin_bot/mvm.rb), `lib/mvm/` | `test/mixin_bot/api/test_computer_api.rb`, `test/mixin_bot/test_mvm.rb`, `test/mixin_bot/test_mvm_registry.rb` |

## Rules to preserve

- **Minimal core runtime:** Core runtime dependencies are strictly `rbnacl` (and `ffi`) and `bigdecimal` (BLAKE3 is pure Ruby in [`lib/mixin_bot/crypto/blake3.rb`](lib/mixin_bot/crypto/blake3.rb)). `require 'mixin_bot'` must never load `activesupport`, `faraday`, `jose`, `thor`, `sha3`, `awesome_print`, `cli-ui`, `eth`, `async`, `base64`, `logger`, or `digest/blake3` (`test/mixin_bot/core_isolation_test.rb` enforces this). Use [`MixinBot::Support`](lib/mixin_bot/support.rb) (including `Support::Base64` and `Support::IndifferentHash`) instead of ActiveSupport core extensions, and [`MixinBot::HTTP::Transport`](lib/mixin_bot/http/transport.rb) (stdlib `Net::HTTP`) instead of Faraday.
- **REST:** Add endpoints with `Client#fetch_get`, `#fetch_post` or `#fetch_post_array`. They return an [`ApiEnvelope`](lib/mixin_bot/models/api_envelope.rb): `res['data']` is the payload and `res['key']` falls back to a key inside it. Keep each existing wrapper's return shape, and add the method to `API_COVERAGE.md`.
- **Errors:** Raise from [the hierarchy](lib/mixin_bot/errors.rb) through [the error mapper](lib/mixin_bot/client/error_mapper.rb). `MixinBot.retryable?` is the retry policy (`TimeoutError`/`ConnectionError < NetworkError < HttpError` are retryable) and `throttle?` marks rate limits. `MixinBot::ArgumentError` subclasses `MixinBot::Error`, not `::ArgumentError`, so `rescue MixinBot::Error` catches local validation and framing failures too; `MixinBot::DecryptionError < ArgumentError` is what `API#decrypt_message` raises for payload failures: write `::ArgumentError` when Ruby's class is meant.
- **Transfers:** New code uses `create_safe_transfer` or keyword-form `create_transfer` with a `spend_key`. The pipeline in `lib/mixin_bot/safe/` selects unspent outputs, builds and encodes, verifies, signs, then submits. Pass amounts as decimal strings and reuse the trace or request id when retrying one intent. Keep the deprecated PIN plus `opponent_id:` form of `create_transfer` working; do not build on legacy `POST /transfers` APIs.
- **CLI:** `require 'mixin_bot/cli'` loads the CLI (decoupled from core) on stdlib `OptionParser` ([runner](lib/mixin_bot/cli/runner.rb)). `mixinbot list` is the method registry. [The registry](lib/mixin_bot/cli/base.rb) excludes infrastructure and interactive methods (`blaze`, `blaze_async`, `upload_attachment`); those stay Ruby-only. Keep stdout structured, diagnostics on stderr and exit codes stable. [cli/schema.rb](lib/mixin_bot/cli/schema.rb) auto-generates `CLISchema` directly from the `CLIRunner` declarations.
- **Configuration:** `MixinBot.configure` runs its block with `instance_exec`, so assignments need `self.`. `MixinBot::API.new(**credentials)` owns its configuration and [registered bots](lib/mixin_bot/registry.rb) freeze theirs.
- **Opt-in integrations:** `require 'mixin_bot'` must stay usable without Rails, `async-websocket`, or `eth`. Load them explicitly via `require 'mixin_bot/rails'`, `require 'mixin_bot/blaze'`, and `require 'mixin_bot/mvm'`. Keep the railtie named `MixinBot::Railtie`: a `MixinBot::Rails` constant would shadow `::Rails` for every caller inside `module MixinBot`.
- **Binary formats:** Build payloads in one ASCII-8BIT String (`MixinBot.utils.pack_uint16/32/64`, `pack_int`, `<<`) and read them with [`MixinBot::Utils::Cursor`](lib/mixin_bot/utils/cursor.rb). Do not bring back Integer-array carriers; the Array-returning `encode_uint*`, `encode_int` and `decode_*` helpers exist for compatibility only.
- **Curve arithmetic:** Use `MixinBot.utils.ed25519_keypair`, `ed25519_sign`, `ed25519_pk_to_curve25519`, `ed25519_sk_to_curve25519`, and `x25519` (libsodium, in [utils/sodium.rb](lib/mixin_bot/utils/sodium.rb), exposed via [crypto/ed25519.rb](lib/mixin_bot/crypto/ed25519.rb)). Pure-Ruby [`MixinBot::Utils::Ed25519Fallback`](lib/mixin_bot/utils/ed25519_fallback.rb) handles only points libsodium refuses (or when `Sodium::CORE` is unavailable); `jose` is dev/test-only as a parity oracle.
- **Scalar multiplication:** Stays on libsodium's `crypto_scalarmult_ed25519_noclamp` and `..._base_noclamp`: one multiplication per product, the scalar taken as it is (the gem's scalars are reduced modulo L, so there is nothing to clamp), the point validated by the call itself. Do not reintroduce a clamping decomposition or a separate `ed25519_point?` check in front of them.
- **JWTs:** `MixinBot.utils.ed25519_jwt` writes the compact JWS for an Ed25519 key, and RSA (`RS512`) JWT signing uses native OpenSSL ([crypto/jwt.rb](lib/mixin_bot/crypto/jwt.rb)). Do not add `jose` back as a runtime dependency.
- **Addresses:** `MIX` and `XIN` addresses use [`MixinBot::Utils::Base58`](lib/mixin_bot/utils/base58.rb) (bitcoin alphabet). Pass binary Strings; it raises `::ArgumentError` for anything else, which callers rely on.

The golden fixtures in `test/fixtures/golden/` and `test/fixtures/transactions/`, `test/mixin_bot/official_alignment_test.rb`, and `test/mixin_bot/official_core_parity_test.rb` pin wire formats and signatures against the official SDKs.

## Docs and releases

- [README.md](README.md) is the entry point and uses absolute links because RubyGems renders it outside the repository. Task guides live in `docs/agent/` and are indexed by [llms.txt](llms.txt). `test/mixin_bot/docs_test.rb` fails on a broken link, an unknown `api.method` reference or an unknown `mixinbot` command in these files, so keep examples runnable.
- `rake doc` builds the YARD reference into `doc/`. Generated output (`doc/`, `.yardoc/`) is ignored, not committed. Fix the YARD comment at any method you change: many wrappers are tagged `@return [Hash]` but return an `ApiEnvelope`.
- [CI](.github/workflows/ci.yml) runs tests on Ruby 4.0 and Ruby 4.1, plus RuboCop and the coverage check on Ruby 4.0, for pull requests and pushes to `main`.
- To release, update [`MixinBot::VERSION`](lib/mixin_bot/version.rb), `Gemfile.lock` and the matching [CHANGELOG.md](CHANGELOG.md) section, then push the `v<version>` tag. [The release workflow](.github/workflows/release.yml) checks the tag, publishes to RubyGems by trusted publishing and attaches the gem with the changelog notes to a GitHub Release. `bundle exec rake build` only builds the gem.

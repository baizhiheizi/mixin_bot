# AGENTS.md — MixinBot

Ruby gem (v3.0.3): Mixin Network REST SDK + `mixinbot` CLI. Parity targets: [bot-api-go-client](https://github.com/MixinNetwork/bot-api-go-client), [bot-api-nodejs-client](https://github.com/MixinNetwork/bot-api-nodejs-client).

## Commands

```bash
bundle install
rake                    # default: test + rubocop (in that order)
rake test               # offline suite only
rake test_live          # LIVE=1 rake test (requires test/config.yml)
rake mixin_bot:api_coverage  # check API_COVERAGE.md has no missing entries
bundle exec ruby benchmark/binary_codec.rb [path/to/lib]  # codec benchmark (allocs + us per call); optional arg = another checkout to compare against
bundle exec ruby benchmark/curve_math.rb [path/to/lib]    # curve math benchmark (keypairs, signatures, encrypted messages, Safe / TIP signing)
rake build              # build .gem
rake rdoc               # generate doc/
```

**Single test**: `ruby -Itest -Ilib test/mixin_bot/some_test.rb`

## Repository layout

```
lib/mixin_bot/
  api.rb + api/*.rb     # One module per API domain (Transfer, Message, Blaze, …)
  client.rb             # Faraday HTTP client → ApiEnvelope
  cli.rb + cli/*.rb     # mixinbot CLI (Thor)
  configuration.rb      # Credentials and hosts
  transaction/          # Raw transaction encode/decode
  utils.rb + utils/*.rb # Crypto (curve math through libsodium), binary codecs (pack_*, Cursor, Base58), key decoding
lib/mvm/                # MVM helpers (excluded from default rake test)
bin/mixinbot            # CLI entrypoint
test/                   # Minitest + WebMock (offline by default)
benchmark/              # reproducible perf benchmarks (not run by rake test)
docs/agent/             # LLM-oriented CLI and cookbook docs
```

## CI and release

- **CI** (`.github/workflows/ci.yml`): `pull_request` and `push` to `main` — `rake test` on Ruby 4.0, `rake rubocop` (4.0), `rake mixin_bot:api_coverage`.
- **Release** (`.github/workflows/release.yml`): push tag `v*` (must match `MixinBot::VERSION`, e.g. tag `v2.1.0` for `VERSION = '2.1.0'`) → `rake build` → RubyGems via [trusted publishing](https://guides.rubygems.org/trusted-publishing/) (OIDC; workflow `release.yml`, no repo secret) → GitHub Release (notes from `CHANGELOG.md`, `.gem` attached).
- **Dependabot** (`.github/dependabot.yml`): weekly Bundler and GitHub Actions updates; Dependabot PRs use the same CI workflow.

## Conventions

- **Ruby** >= 4.0 (CI: 4.0)
- **HTTP responses**: `MixinBot::Models::ApiEnvelope` — use `res['data']` or delegated keys
- **Safe transfers**: require `spend_key`; prefer `create_safe_transfer` / `create_transfer` (Safe pipeline)
- **Legacy APIs**: `create_legacy_transfer`, `POST /transfers` — deprecated, warns once
- **Tests**: offline WebMock stubs by default; `LIVE=1 rake test` for integration
- **MVM tests**: excluded from `rake test`; run separately if needed
- **Binary codecs** (transactions, NFO memos, invoices): build payloads in one ASCII-8BIT String (`MixinBot.utils.pack_uint16/32/64`, `pack_int` + `<<`) and read them with `MixinBot::Utils::Cursor`. Do not reintroduce Integer-array carriers; the Array-based `encode_uint*` / `encode_int` / `decode_*` helpers stay only for backward compatibility
- **Curve arithmetic**: go through `MixinBot.utils.ed25519_keypair` / `ed25519_sign` / `ed25519_pk_to_curve25519` / `x25519` (libsodium, bound in `lib/mixin_bot/utils/sodium.rb`). Do not call `JOSE::JWA::Ed25519`, `JOSE::JWA::X25519` or `JOSE::JWA::Edwards25519Point` for keys, signatures or scalar multiplication: pure Ruby, about 6 ms and 44 000 objects per scalar multiplication. They remain only as the fallback inside `utils/crypto.rb`, for the points libsodium refuses
- **Scalar multiplication** is libsodium's `crypto_scalarmult_ed25519_noclamp` / `..._base_noclamp`: one multiplication per product, the scalar taken as it is (the gem's scalars are reduced modulo L, so there is nothing to clamp), and the point validated by the call itself. They refuse what `crypto_core_ed25519_is_valid_point` refuses, plus a product that is the identity — `ed25519_base_mult` / `ed25519_point_mult` return that themselves. Do not reintroduce a clamping decomposition or a separate `ed25519_point?` check in front of them
- **JWTs**: `MixinBot.utils.ed25519_jwt` writes the compact JWS for an Ed25519 key (JOSE's header, claims sorted by name, libsodium signature). Do not rebuild it on `JOSE::JWK` / `JOSE::JWT`; the RSA path and a key libsodium does not sign with still go through JOSE
- **Addresses**: `MIX` / `XIN` addresses are Base58 through `MixinBot::Utils::Base58` (bitcoin alphabet, same output as the base58 gem, which is much slower). Pass binary Strings: it rejects other encodings as the gem does
- **Lint**: RuboCop via `rake` (runs after tests in default task)

## CLI boundaries

Interactive API methods are **excluded** from `mixinbot call` (defined in `CLIHelpers::INTERACTIVE_API_METHODS` at `lib/mixin_bot/cli/base.rb:28`):
- `start_blaze_connect`, `blaze`, `upload_attachment`

Use the Ruby API + EventMachine for Blaze (see `examples/blaze.rb`).

Agent-friendly CLI features:
- `mixinbot schema -o json` — machine-readable command schema
- `--output json|yaml|pretty` — structured stdout; auto JSON when piped
- `mixinbot list --limit N --offset N -o json` — bounded method registry

See [docs/agent/cli.md](docs/agent/cli.md).

## Error types

Custom errors in `lib/mixin_bot/errors.rb`: `ResponseError`, `UnauthorizedError`, `InsufficientBalanceError`, `UtxoInsufficientError`, `PinError`, `NotFoundError`, etc.

`MixinBot::ArgumentError` subclasses `StandardError`, not Ruby's `ArgumentError`: inside `module MixinBot` a bare `raise ArgumentError` raises it. Write `::ArgumentError` when Ruby's class is meant — `MixinBot::Utils::Base58` does, so that a `rescue ArgumentError` around address parsing keeps catching what the base58 gem raised.

CLI maps these to structured error kinds (`auth`, `api_error`, `not_found`, …) when `--output json`.

## What not to do

- Do not commit secrets (`test/config.yml`, keystore files with real keys)
- Do not use legacy transfer APIs in new code
- Do not expect Blaze WebSocket flows to work via CLI

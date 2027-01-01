# MixinBot

[![CI](https://github.com/an-lee/mixin_bot/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/an-lee/mixin_bot/actions/workflows/ci.yml)

Ruby 4.0+ SDK and `mixinbot` CLI for [Mixin Network](https://developers.mixin.one/docs): REST calls, **Safe** UTXO transfers (single-sig and multisig), HTTP and encrypted messaging, Mixin Computer helpers, and opt-in Blaze WebSocket, Rails, and MVM integrations.

The gem tracks the official [bot-api-go-client](https://github.com/MixinNetwork/bot-api-go-client) Go SDK and [bot-api-nodejs-client](https://github.com/MixinNetwork/bot-api-nodejs-client) Node SDK. See [API_COVERAGE.md](https://github.com/an-lee/mixin_bot/blob/main/API_COVERAGE.md) for the mapping to Ruby methods.

## Requirements and installation

Ruby **4.0 or later** is required. Add `mixin_bot` to your `Gemfile`:

```ruby
# Gemfile
gem 'mixin_bot'
```

Run `bundle install`, or install globally with `gem install mixin_bot` to get the `mixinbot` executable without Bundler.

Core runtime dependencies are minimal: only `bigdecimal` and `rbnacl` (plus `ffi`). BLAKE3 is pure Ruby, HTTP uses stdlib `Net::HTTP`, JWT/OAEP use OpenSSL, and the CLI uses stdlib `OptionParser`.

### Optional integrations

| Integration | Extra gem / requirement | Load with |
| --- | --- | --- |
| Blaze WebSocket (`api.blaze`, `Reactor`, `Router`, Puma plugin) | `gem 'async-websocket', '~> 0.30'` | `require 'mixin_bot/blaze'` (lazy-loaded by `api.blaze` and `api.authorize_code`) |
| Rails (generators, poller, transfer ledger, Noticed channel) | `gem 'rails'` (plus `async-websocket` if using Blaze) | `require 'mixin_bot/rails'` |
| MVM (`MVM.bridge`, `MVM.nft`, `MVM.registry`, `MVM.scan`) | `gem 'eth', '>= 0.5.17', '< 0.6'` | `require 'mixin_bot/mvm'` |
| CLI (`mixinbot` executable) | None (stdlib `OptionParser`) | `mixinbot` binary, or `require 'mixin_bot/cli'` |
| Mixin Computer (`MixinBot::Computer` / `api.get_computer_info`) | None (built-in) | Included with `require 'mixin_bot'` |
| Native kernel-node helpers (`encode_raw_transaction_native`, `decode_raw_transaction_native`, and the `node` CLI subcommand) | External `mixin` binary on `PATH` | Automatic when `mixin` is installed |

## Quick start

Get your app and session credentials from the [Mixin Developer Dashboard](https://developers.mixin.one/dashboard) and load them from environment variables or a secret store.

### 1. Configure credentials

```ruby
require 'mixin_bot'

MixinBot.configure do
  self.app_id = ENV.fetch('MIXIN_APP_ID')
  self.session_id = ENV.fetch('MIXIN_SESSION_ID')
  self.session_private_key = ENV.fetch('MIXIN_SESSION_PRIVATE_KEY')
  self.server_public_key = ENV.fetch('MIXIN_SERVER_PUBLIC_KEY')
  self.spend_key = ENV['MIXIN_SPEND_KEY'] # needed for Safe transfers and signing
end
```

The block runs via `instance_exec` against the configuration object, so assign with `self.` — a bare `app_id = ...` only creates a local variable.

| Field | Alias | Required | Notes |
| --- | --- | --- | --- |
| `app_id` | `client_id` | Yes | Bot or user UUID |
| `session_id` | — | Yes | Session UUID |
| `session_private_key` | `private_key` | Yes | Ed25519 32-byte seed or 64-byte full key (hex or Base64), or RSA PEM for legacy sessions |
| `server_public_key` | `pin_token` | Yes | Server public key (hex or Base64) |
| `spend_key` | — | Transfers | Ed25519 spend private key (32-byte seed or 64-byte full key, hex or Base64) |
| `client_secret` | — | OAuth | Needed for `api.oauth_token` code exchange |
| `proxy` | — | No | HTTP/HTTPS proxy URL (`String`, `URI`, `Hash`, or `MixinBot::Proxy`) |
| `http_timeout` | — | No | Positive timeout in seconds (`nil` keeps `Net::HTTP` defaults) |

For isolated clients or multiple bots in one process, instantiate directly or register by name (see [configuration.rb](https://github.com/an-lee/mixin_bot/blob/main/lib/mixin_bot/configuration.rb) for all fields):

```ruby
other = MixinBot::API.new(app_id:, session_id:, session_private_key:, server_public_key:)

MixinBot.register_bot :shop,
                      app_id: ENV.fetch('SHOP_APP_ID'),
                      session_id: ENV.fetch('SHOP_SESSION_ID'),
                      session_private_key: ENV.fetch('SHOP_SESSION_PRIVATE_KEY'),
                      server_public_key: ENV.fetch('SHOP_SERVER_PUBLIC_KEY'),
                      spend_key: ENV['SHOP_SPEND_KEY']

MixinBot.bot(:shop).me # configuration is frozen after registration
```

### 2. Make your first call and check balances

```ruby
api = MixinBot.api

me = api.me
puts me['full_name'] # ApiEnvelope reads through response['data']

balance = api.asset_balance(asset_id) # BigDecimal sum of first page (up to 250 unspent outputs)
```

#### Working with responses

`MixinBot::Client` returns a [`MixinBot::Models::ApiEnvelope`](https://github.com/an-lee/mixin_bot/blob/main/lib/mixin_bot/models/api_envelope.rb):

```ruby
res = api.me
res['data']['user_id'] # nested payload
res['user_id']         # falls back to a key inside 'data'
res.to_h               # raw Hash
```

A few wrappers return a different type: `asset_balance` returns a `BigDecimal`, `upload_attachment` returns the attachment record Hash, `create_user` returns the response merged with `private_key`, and `create_safe_transfer` returns a [`MixinBot::Models::SafeMultisigRequest`](https://github.com/an-lee/mixin_bot/blob/main/lib/mixin_bot/models/safe_multisig_request.rb) when spending multi-member UTXOs.

### 3. Send a Safe transfer

Pass amounts as decimal strings and reuse the same `trace_id` when retrying one payment intent:

```ruby
require 'securerandom'

api.create_transfer(
  members: recipient_user_id, # or an Array with threshold: for multisig recipients
  asset_id: 'ASSET_UUID',
  amount: '0.01',
  memo: 'payment',
  trace_id: SecureRandom.uuid
)
```

Keyword-form `create_transfer` runs the Safe pipeline: select unspent outputs, build and encode the transaction, verify it with the network, sign with `spend_key`, and submit. Multi-member Safe UTXOs (including 1-of-2 wallets) are routed through `api.create_safe_multisig_transfer` automatically; see the [SDK cookbook](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/cookbook.md#send-a-safe-transfer) for explicit receivers and multi-step signing. The older PIN plus `opponent_id:` form (`POST /transfers`) is deprecated.

### 4. Send a message

```ruby
conversation_id = api.unique_uuid(recipient_user_id)
api.send_text_message(conversation_id:, data: 'Hello from MixinBot')
```

See [Messaging and Blaze](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/messaging.md) for rich message types, encrypted messages, and receiving events over the Blaze WebSocket.

### 5. Handle errors

```ruby
begin
  api.create_transfer(members: recipient_user_id, asset_id: 'ASSET_UUID', amount: '0.01', trace_id:)
rescue MixinBot::RateLimitError => e
  sleep(Integer(e.retry_after, exception: false) || 60) # retry_after is the raw Retry-After header String; e.throttle? is true
rescue MixinBot::NetworkError => e
  # TimeoutError / ConnectionError: outcome may be unknown — reconcile by trace_id
  warn "network error (retryable=#{MixinBot.retryable?(e)}): #{e.message}"
rescue MixinBot::APIError => e
  warn "code=#{e.code} request_id=#{e.request_id} retryable=#{MixinBot.retryable?(e)}"
end
```

All errors inherit from `MixinBot::Error` (see [errors.rb](https://github.com/an-lee/mixin_bot/blob/main/lib/mixin_bot/errors.rb)), including local validation failures (`MixinBot::ArgumentError`, which is not Ruby's `::ArgumentError`) and `MixinBot::DecryptionError`.

## CLI quick start

```sh
mixinbot call me -k /path/to/keystore.json --data-only -o json
mixinbot list transfer --limit 10 -o json
mixinbot schema -o json
# omit spend_key in dry-run keystores (preview prints the spend_key it receives)
mixinbot transfer "$RECIPIENT_ID" -k /path/to/preview_keystore.json \
  --asset "$ASSET_ID" --amount '0.01' --trace "$TRACE_ID" --dry-run -o json
```

See the [CLI guide](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/cli.md) for credentials, global options, output formats, and error kinds.

## Documentation

| Task | Guide |
| --- | --- |
| Inspect outputs, build payment links, send Safe/multisig transfers, use OAuth/TIP, or handle errors | [SDK cookbook](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/cookbook.md) |
| Discover commands, pass keystores, script JSON output, and handle CLI errors | [CLI guide](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/cli.md) |
| Send HTTP or encrypted messages, decrypt payloads, and receive Blaze events (Reactor, Router, Puma) | [Messaging and Blaze](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/messaging.md) |
| Add Mixin login, message handlers, output polling, a transfer ledger, or notifications in Rails | [Rails integration](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/rails.md) |
| Find the Ruby method for a Go or Node SDK feature | [API coverage map](https://github.com/an-lee/mixin_bot/blob/main/API_COVERAGE.md) |
| Browse every class and method | [RubyDoc.info](https://www.rubydoc.info/gems/mixin_bot), or run `bundle exec rake doc` locally |
| Review releases and breaking changes | [Changelog](https://github.com/an-lee/mixin_bot/blob/main/CHANGELOG.md) |
| Orient a coding agent or contributor | [llms.txt](https://github.com/an-lee/mixin_bot/blob/main/llms.txt) and [AGENTS.md](https://github.com/an-lee/mixin_bot/blob/main/AGENTS.md) |

## Development

From a source checkout:

```sh
bundle install
bundle exec rake                         # offline test suite, then RuboCop
bundle exec rake mixin_bot:api_coverage  # verify API_COVERAGE.md has no missing rows
bundle exec rake doc                     # build YARD docs into doc/
```

See [AGENTS.md](https://github.com/an-lee/mixin_bot/blob/main/AGENTS.md) for the code map, architecture rules, benchmarks, documentation tests, and release process.

## References

- [Mixin developer documentation](https://developers.mixin.one/docs)
- [Mixin API overview](https://developers.mixin.one/api)

## License

[MIT](https://github.com/an-lee/mixin_bot/blob/main/MIT-LICENSE)

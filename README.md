# MixinBot

[![CI](https://github.com/an-lee/mixin_bot/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/an-lee/mixin_bot/actions/workflows/ci.yml)

Ruby SDK and `mixinbot` CLI for [Mixin Network](https://developers.mixin.one/docs): REST calls, **Safe** UTXO transfers, Blaze messaging, invoices and mix addresses, and optional Mixin Computer (MVM) helpers.

The gem tracks the official [bot-api-go-client](https://github.com/MixinNetwork/bot-api-go-client) Go SDK and [bot-api-nodejs-client](https://github.com/MixinNetwork/bot-api-nodejs-client) Node SDK. [API_COVERAGE.md](https://github.com/an-lee/mixin_bot/blob/main/API_COVERAGE.md) maps their features to Ruby methods.

## Installation

Ruby **4.0 or later** is required.

```ruby
# Gemfile
gem 'mixin_bot'
```

Run `bundle install`, or `gem install mixin_bot` to get the `mixinbot` executable without Bundler. Core runtime dependencies are only `rbnacl`, `blake3-rb` (plus `ffi`), and `bigdecimal` — HTTP uses stdlib `Net::HTTP`, JWT/OAEP use OpenSSL, and the CLI uses stdlib `OptionParser`.

Optional integrations are opt-in:

- **Blaze WebSocket** (`api.blaze`, `MixinBot::Blaze::Reactor`, Puma plugin): add `gem 'async-websocket', '~> 0.30'` and `require 'mixin_bot/blaze'` (also lazy-loaded by `api.blaze` and `api.authorize_code`).
- **MVM** (`MVM.bridge`, `MVM.nft`, `MVM.registry`, `MVM.scan`): add `gem 'eth', '>= 0.5.17', '< 0.6'` and `require 'mixin_bot/mvm'`.
- **Native kernel-node commands**: install the optional `mixin` binary for experimental `node` subcommands and `encode_raw_transaction_native` / `decode_raw_transaction_native`.

## Quick start

Get the app and session credentials from the [Mixin Developer Dashboard](https://developers.mixin.one/dashboard) and provide them from your application's environment or secret store:

```ruby
require 'mixin_bot'

MixinBot.configure do
  self.app_id = ENV.fetch('MIXIN_APP_ID')
  self.session_id = ENV.fetch('MIXIN_SESSION_ID')
  self.session_private_key = ENV.fetch('MIXIN_SESSION_PRIVATE_KEY')
  self.server_public_key = ENV.fetch('MIXIN_SERVER_PUBLIC_KEY')
  self.spend_key = ENV['MIXIN_SPEND_KEY'] # Safe transfers and signing
end

api = MixinBot.api
puts api.me['full_name']
```

`MixinBot.configure` sets the default client. `MixinBot::API.new(**credentials)` builds a client with its own configuration. [Configuration](https://github.com/an-lee/mixin_bot/blob/main/lib/mixin_bot/configuration.rb) lists the accepted fields, key formats and credential aliases; `client_secret` is needed for OAuth token exchange.

Send assets with the Safe API. Amounts are decimal strings, and the same `trace_id` identifies one payment intent:

```ruby
api.create_transfer(
  members: recipient_user_id, # or an Array with threshold: for multisig
  asset_id: 'ASSET_UUID',
  amount: '0.01',
  memo: 'payment',
  trace_id: SecureRandom.uuid
)
```

Keyword-form `create_transfer` runs the Safe pipeline: select unspent outputs, build, verify, sign with `spend_key`, and submit. Inputs belonging to a multi-member Safe UTXO (including 1-of-2 wallets) are routed through the Safe multisig API automatically; call `api.create_safe_multisig_transfer` directly (see the [SDK cookbook](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/cookbook.md#send-a-safe-transfer)) for explicit receivers or multi-step signing. The older PIN-based `POST /transfers` API is deprecated.

### HTTP responses

`MixinBot::Client` returns a [`MixinBot::Models::ApiEnvelope`](https://github.com/an-lee/mixin_bot/blob/main/lib/mixin_bot/models/api_envelope.rb):

```ruby
res = api.me
res['data']['user_id'] # the response payload
res['user_id']         # falls back to a key inside the payload
res.to_h               # the raw Hash
```

Most wrappers return that envelope. A few return something else: `asset_balance` returns a `BigDecimal`, `upload_attachment` the attachment record, and `create_user` the response merged with the new user's private key. API failures raise [`MixinBot::APIError`](https://github.com/an-lee/mixin_bot/blob/main/lib/mixin_bot/errors.rb) subclasses.

## CLI

```sh
mixinbot call me -k /path/to/keystore.json --data-only -o json
mixinbot list transfer --limit 10 -o json
mixinbot schema -o json
```

The [CLI guide](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/cli.md) covers credentials, method discovery, structured output and error kinds.

## Documentation

| To | Read |
| --- | --- |
| Inspect outputs, build a payment link, send a transfer, use OAuth or handle errors | [SDK cookbook](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/cookbook.md) |
| Send messages or receive them over Blaze (Async, Puma) | [Messaging and Blaze](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/messaging.md) |
| Add Mixin login, message handlers, transfer tracking or notifications to a Rails app | [Rails integration](https://github.com/an-lee/mixin_bot/blob/main/docs/agent/rails.md) |
| Find the Ruby method for a Go or Node SDK feature | [API coverage map](https://github.com/an-lee/mixin_bot/blob/main/API_COVERAGE.md) |
| Browse every class and method | [RubyDoc.info](https://www.rubydoc.info/gems/mixin_bot), or `bundle exec rake doc` for a local build |
| See what changed | [Changelog](https://github.com/an-lee/mixin_bot/blob/main/CHANGELOG.md) |
| Get oriented as a coding agent | [llms.txt](https://github.com/an-lee/mixin_bot/blob/main/llms.txt) and [AGENTS.md](https://github.com/an-lee/mixin_bot/blob/main/AGENTS.md) |

## Development

From a source checkout, run `bundle install` and `bundle exec rake` for the offline test suite and RuboCop. [AGENTS.md](https://github.com/an-lee/mixin_bot/blob/main/AGENTS.md) describes the code map, conventions, documentation and release process.

## References

- [Mixin developer documentation](https://developers.mixin.one/docs)
- [Mixin API overview](https://developers.mixin.one/api)

## License

[MIT](https://github.com/an-lee/mixin_bot/blob/main/MIT-LICENSE)

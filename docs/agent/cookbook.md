# MixinBot SDK cookbook

Task recipes for the Ruby SDK and the `mixinbot` CLI. Ruby examples use `api = MixinBot.api` after [configuring credentials](../../README.md#quick-start). CLI examples read the keystore path from `$KEYSTORE` (see the [CLI guide](cli.md)); replace upper-case placeholders with your values.

## Inspect a bot and its unspent outputs

```ruby
profile = api.me['data']
outputs = api.safe_outputs(asset: asset_id, state: 'unspent', limit: 10)['data']
balance = api.asset_balance(asset_id) # sum of unspent outputs, as a BigDecimal
```

```sh
mixinbot call me -k "$KEYSTORE" --data-only -o json
mixinbot call safe_outputs -k "$KEYSTORE" --data-only -o json \
  -d '{"asset":"ASSET_UUID","state":"unspent","limit":10}'
```

Use the asset's UUID for the chain you mean. `safe_outputs` defaults to **250 outputs** per page, omits empty query parameters, and omits `offset` unless positive (mirroring the Go SDK). `asset_balance` sums a single default page (250 outputs); page through `safe_outputs` with `offset:` and `order: 'ASC'` for accounts with more unspent outputs. `build_utxos` likewise fetches `limit: 250` unspent outputs in API order (up to 256 inputs maximum). These reads need session credentials only.

## Build a payment link

```ruby
url = api.safe_pay_url(
  members: [recipient_id],
  threshold: 1,
  asset_id: asset_id,
  amount: '0.01',
  memo: 'payment',
  trace_id: trace_id
)
```

```sh
mixinbot pay --members "$RECIPIENT_ID" --asset "$ASSET_ID" \
  --amount '0.01' --trace "$TRACE_ID" -o json
```

The CLI places the URL in `.data.url`. Both build the link locally with no network call or credentials. For other formats see [`MixinBot::UrlScheme`](../../lib/mixin_bot/url_scheme.rb) (deep links), [`MixinBot::MixAddress`](../../lib/mixin_bot/address.rb) (`MIX` addresses), and [`MixinBot::Invoice`](../../lib/mixin_bot/invoice.rb) (`MIN` invoices).

## Send a Safe transfer

The sender must be Safe-registered and hold an Ed25519 `spend_key`. Pass the amount as a decimal string. Create and persist the `trace_id` when the payment intent is created, and reuse it for every retry.

Preview the CLI call first. Use a keystore without a spend key for this step, because the preview prints whatever spend key it is given:

```sh
mixinbot transfer "$RECIPIENT_ID" -k "$PREVIEW_KEYSTORE" \
  --asset "$ASSET_ID" --amount '0.01' --trace "$TRACE_ID" --dry-run -o json
```

`--dry-run` only loads the keystore and prints the arguments it would pass to Ruby. It makes no request and checks neither the recipient, the balance, nor the available outputs. Before submitting, confirm the asset and chain, amount, recipient, and trace id with whoever owns the funds.

```sh
mixinbot transfer "$RECIPIENT_ID" -k "$KEYSTORE" \
  --asset "$ASSET_ID" --amount '0.01' --memo payment --trace "$TRACE_ID" -o json
```

```ruby
result = api.create_safe_transfer(
  members: recipient_id, # or an Array of member ids with threshold: for multisig
  asset_id: asset_id,
  amount: '0.01',
  memo: 'payment',
  trace_id: trace_id
)
transaction_hash = result.dig('data', 0, 'transaction_hash')
```

The CLI prints `data.transaction_hash` on success. The [pipeline](../../lib/mixin_bot/safe/transfer_pipeline.rb) selects unspent outputs, builds and encodes the transaction, asks the network to verify it, signs, and submits.

- **Unknown outcome:** a timeout or connection error can leave a submitted transfer in doubt. Do not generate a new trace id. Check `api.safe_snapshot_by_trace(trace_id)` or `api.safe_transaction(trace_id)`, and resend with the same trace id only when nothing landed; the network deduplicates on it.
- **Multisig recipients:** pass `members: [id1, id2, id3], threshold: 2` for a 2-of-3 output.
- **Spending multisig UTXOs:** outputs with more than one receiver (including a 1-of-2 wallet with threshold 1) cannot use `/safe/transaction/requests`. `create_safe_transfer` routes those inputs to the Safe multisig pipeline automatically and returns a [`MixinBot::Models::SafeMultisigRequest`](../../lib/mixin_bot/models/safe_multisig_request.rb) instead of the single-sig `ApiEnvelope`. You can also call `api.create_safe_multisig_transfer` directly with `members:`/`threshold:`/`amount:` or an explicit `receivers:` array for multiple outputs, UUID or `XIN` members, and any threshold:

  ```ruby
  request = api.create_safe_multisig_transfer(
    utxos: multisig_utxos,
    receivers: [{ members: [recipient_id], threshold: 1, amount: '0.01' }],
    trace_id: trace_id,
    spend_key: spend_key
  )
  request.signed? # also #revoked? and #assert_signed!
  ```

  Before signing, the method verifies that the API's `raw_transaction` decodes to the same unsigned Blake3 payload hash as the locally built transaction. Tampered payloads raise `MixinBot::MultisigRequestMismatchError`, revoked requests raise `MixinBot::MultisigRequestRevokedError`, and a request below threshold is returned for the other members to sign unless `require_signed: true` is passed, which raises `MixinBot::MultisigSigningIncompleteError`. Reusing a trace id that is already signed returns the request without signing again.
- **Lower-level steps:** `build_utxos` → `build_safe_transaction` → `MixinBot.utils.encode_raw_transaction` → `create_safe_transaction_request` (or `verify_raw_transaction` for batches) → `sign_safe_transaction` → `send_safe_transaction` are all available individually.

`create_transfer` with keyword arguments is an alias for the Safe pipeline. The older form `create_transfer(pin, opponent_id:, ...)` sends through the deprecated `POST /transfers` API and warns once; avoid it in new code.

To inspect a saved raw transaction, run `mixinbot decodetx "$RAW_TX_HEX" -o json` or `MixinBot.utils.decode_raw_transaction(raw_hex)`.

## OAuth, PIN and registration

- **Web login:** build the authorization URL with `api.request_oauth('PROFILE:READ')`, then exchange the code with `api.oauth_token(code)`. Pass `code_verifier:` when the request used PKCE. The exchange needs `client_secret`. In Rails, start from the [authentication generator](rails.md#sign-in-with-mixin).
- **Bot authorization:** `api.authorize_code(app_id: target_app_id, scope: ['PROFILE:READ'], pin: pin)` approves another app's request through a short Blaze WebSocket connection, so it requires the optional `gem 'async-websocket', '~> 0.30'`. CLI: `mixinbot authcode -k "$KEYSTORE" -c "$TARGET_APP_ID" -s PROFILE:READ -o json`, with `pin` in the keystore.
- **PIN:** `api.verify_pin(pin)` checks a PIN (`mixinbot verifypin PIN`). `api.encrypt_pin(pin)` encrypts one locally (`mixinbot encrypt PIN`).
- **Create a Safe user end-to-end:** `api.create_safe_user(name)` generates session and spend keypairs, creates the network user (running the app billing preflight unless `force: true`), sets the TIP PIN, waits briefly for propagation, and registers on Safe. It returns a ready-to-use keystore Hash (`:app_id`, `:session_id`, `:session_private_key`, `:server_public_key`, `:spend_key`).
- **Migrate a legacy user to Safe:** `api.migrate_to_safe(spend_key:, pin:)` upgrades a legacy user (pass the current 6-digit `pin` only when the user does not yet have a TIP PIN) and returns `true` if already Safe-enabled, or `{ spend_key: <hex> }`.
- **TIP:** `api.prepare_tip_key(counter)` generates a key pair whose `:public_key` already includes the appended counter (40 bytes / 80 hex chars), and `api.update_pin(pin:, old_pin:)` sets the new PIN (`old_pin` must be a 6-digit PIN when upgrading). Note that `api.update_tip_pin(pin, pub_tip)` expects a raw 32-byte (64-hex) Ed25519 public key rather than the counter-appended key returned by `prepare_tip_key`, which is why `mixinbot updatetip` currently fails with `invalid public key`. Use `api.prepare_tip_key` + `api.update_pin` in Ruby instead (see `create_safe_user` in [user.rb](../../lib/mixin_bot/api/user.rb)).
- **Safe registration:** [`api.safe_register(spend_key)`](../../lib/mixin_bot/api/user.rb) registers an existing user on Safe (`mixinbot saferegister -k "$KEYSTORE" --spend_key "$SPEND_KEY_HEX"`).

Keep PINs and keys out of command-line arguments and shell history where you can; load them from a secret store in Ruby.

## Handle API errors

Mixin API failures raise subclasses of [`MixinBot::APIError`](../../lib/mixin_bot/errors.rb):

```ruby
begin
  api.create_safe_transfer(members: recipient_id, asset_id: asset_id, amount: '0.01', trace_id: trace_id)
rescue MixinBot::RateLimitError => e
  sleep(Integer(e.retry_after, exception: false) || 60) # retry_after is the raw header String; throttle? is true
rescue MixinBot::NetworkError => e
  # TimeoutError / ConnectionError (subclasses of HttpError): outcome may be unknown — reconcile by trace_id
  warn "network error (retryable=#{MixinBot.retryable?(e)}): #{e.message}"
rescue MixinBot::APIError => e
  warn "code=#{e.code} request_id=#{e.request_id} retryable=#{MixinBot.retryable?(e)}"
end
```

- `MixinBot.retryable?(error)` is the canonical retry decision for API and transport errors (`TimeoutError`, `ConnectionError`, `NetworkError`, `TransientError`, `ServerError`, and `ResponseError` with code >= 500).
- [`MixinBot::HTTP::Transport`](../../lib/mixin_bot/http/transport.rb) automatically retries idempotent HTTP methods (`GET`, `PUT`, `HEAD`, `OPTIONS`, `DELETE`), never `POST`. A retryable `NetworkError` on a write does not prove it failed — reconcile transfers by `trace_id` before sending again.
- `RateLimitError#retry_after` stores the raw `Retry-After` header `String` (integer seconds or an HTTP-date) when sent by the server; convert it to a numeric duration before passing it to `sleep`.
- Other `MixinBot::Error` subclasses that are **not** `APIError` (or specialize it):
  - `UtxoInsufficientError < InsufficientBalanceError` — selected UTXOs cannot cover the requested amount (`#total_input`, `#total_output`, `#output_size`).
  - `InsufficientAppBillingError` — app prepaid billing credit preflight failed before `create_user` / `create_safe_user`.
  - `MixinBot::ArgumentError` — local validation and framing failures (not Ruby's `::ArgumentError`).
  - `MixinBot::DecryptionError < ArgumentError` — `api.decrypt_message` failed on malformed or unauthenticated ciphertext; data-driven and non-retryable, so record and discard instead of retrying.
  - `MultisigRequestMismatchError`, `MultisigRequestRevokedError`, `MultisigSigningIncompleteError` — Safe multisig verification and signing failures.

## Multiple bots and optional integrations

Create isolated clients directly with `MixinBot::API.new(**credentials)`, or register named bots with frozen configs via `MixinBot.register_bot`:

```ruby
shop = MixinBot.register_bot(
  :shop,
  app_id: ENV.fetch('SHOP_APP_ID'),
  session_id: ENV.fetch('SHOP_SESSION_ID'),
  session_private_key: ENV.fetch('SHOP_SESSION_PRIVATE_KEY'),
  server_public_key: ENV.fetch('SHOP_SERVER_PUBLIC_KEY'),
  spend_key: ENV['SHOP_SPEND_KEY']
)
shop.me
MixinBot.bot(:shop).assets # raises KeyError for an unknown name
```

- **Mixin Computer** (`MixinBot::Computer` and `api.get_computer_info`, etc.) is included with `require 'mixin_bot'`.
- **MVM** (`MVM.bridge`, `MVM.nft`, `MVM.registry`, `MVM.scan`) is opt-in: add `gem 'eth', '>= 0.5.17', '< 0.6'` and `require 'mixin_bot/mvm'`.

## Find a method

`mixinbot list [FILTER]` lists callable API methods with their Ruby module, and `mixinbot schema -o json` describes the CLI commands. [API_COVERAGE.md](../../API_COVERAGE.md) groups methods by domain with their HTTP paths, and [RubyDoc.info](https://www.rubydoc.info/gems/mixin_bot) has the generated signatures.

## Messaging and Rails

- [Messaging and Blaze](messaging.md): send HTTP or encrypted messages, decrypt payloads, and receive Blaze events.
- [Rails integration](rails.md): Mixin login, message handlers, output polling, a transfer ledger, and notifications.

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

Use the asset's UUID for the chain you mean. `asset_balance` adds up a single page (500 outputs by default); page through `safe_outputs` with `limit:` and `offset:` for larger sets. These reads need session credentials only.

## Build a payment link

```sh
mixinbot pay --members "$RECIPIENT_ID" --asset "$ASSET_ID" \
  --amount '0.01' --trace "$TRACE_ID" -o json
```

The URL is in `.data.url`. `pay` builds the link locally: it sends nothing and needs no credentials. The Ruby equivalent is [`api.safe_pay_url`](../../lib/mixin_bot/api/payment.rb). For other formats see [`MixinBot::UrlScheme`](../../lib/mixin_bot/url_scheme.rb) (deep links), [`MixinBot::MixAddress`](../../lib/mixin_bot/address.rb) (`MIX` addresses) and [`MixinBot::Invoice`](../../lib/mixin_bot/invoice.rb) (`MIN` invoices).

## Send a Safe transfer

The sender must be Safe-registered and hold an Ed25519 `spend_key`. Pass the amount as a decimal string. Create and store the trace id when the payment intent is created, and reuse it for every retry.

Preview the CLI call first. Use a keystore without a spend key for this step, because the preview prints whatever spend key it is given:

```sh
mixinbot transfer "$RECIPIENT_ID" -k "$PREVIEW_KEYSTORE" \
  --asset "$ASSET_ID" --amount '0.01' --trace "$TRACE_ID" --dry-run -o json
```

`--dry-run` only loads the keystore and prints the arguments it would pass to Ruby. It makes no request and checks neither the recipient, the balance nor the available outputs. Before submitting, confirm the asset and chain, amount, recipient and trace id with whoever owns the funds.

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

The CLI prints `data.transaction_hash` on success. The [pipeline](../../lib/mixin_bot/api/transfer.rb) selects unspent outputs, builds and encodes the transaction, asks the network to verify it, signs, and submits.

- **Unknown outcome:** a timeout or connection error can leave a submitted transfer in doubt. Do not generate a new trace id. Check `api.safe_snapshot_by_trace(trace_id)` or `api.safe_transaction(trace_id)`, and resend with the same trace id only when nothing landed; the network deduplicates on it.
- **Multisig recipients:** pass `members: [id1, id2, id3], threshold: 2` for a 2-of-3 output.
- **Spending multisig UTXOs:** outputs with more than one receiver (including a 1-of-2 wallet with threshold 1) cannot use `/safe/transaction/requests`; `create_safe_transfer` routes those inputs to the Safe multisig pipeline automatically, or call `api.create_safe_multisig_transfer` directly. It accepts `members:`/`threshold:`/`amount:` like `create_safe_transfer`, or an explicit `receivers:` array for multiple outputs, UUID or `XIN` members, and any threshold:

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
- **Lower-level steps:** `build_utxos`, `build_safe_transaction`, `verify_raw_transaction`, `sign_safe_transaction` and `send_safe_transaction` are available individually.

`create_transfer` with keyword arguments is an alias for the Safe pipeline. The older form `create_transfer(pin, opponent_id:, ...)` sends through the deprecated `POST /transfers` API and warns once; avoid it in new code.

To read a saved raw transaction, run `mixinbot decodetx "$RAW_TX_HEX" -o json` or `MixinBot.utils.decode_raw_transaction(raw_hex)`.

## OAuth, PIN and registration

- **Web login:** build the authorization URL with `api.request_oauth('PROFILE:READ')`, then exchange the code with `api.oauth_token(code)`. Pass `code_verifier:` when the request used PKCE. The exchange needs `client_secret`. In Rails, start from the [authentication generator](rails.md#sign-in-with-mixin).
- **Bot authorization:** `api.authorize_code(app_id: target_app_id, scope: ['PROFILE:READ'], pin: pin)` approves another app's request through a short Blaze connection. CLI: `mixinbot authcode -k "$KEYSTORE" -c "$TARGET_APP_ID" -s PROFILE:READ -o json`, with `pin` in the keystore.
- **PIN:** `api.verify_pin(pin)` checks a PIN (`mixinbot verifypin PIN`). `api.encrypt_pin(pin)` encrypts one locally (`mixinbot encrypt PIN`).
- **TIP:** `api.prepare_tip_key(counter)` generates a key pair for a TIP update and `api.update_pin(pin:, old_pin:)` sets the new PIN; `old_pin` must be a 6-digit PIN. `create_safe_user` in [user.rb](../../lib/mixin_bot/api/user.rb) shows the sequence for a new user. `mixinbot updatetip` currently fails with `invalid public key`, so use the Ruby API.
- **Safe registration:** [`api.safe_register(spend_key)`](../../lib/mixin_bot/api/user.rb) registers an existing user (`mixinbot saferegister -k "$KEYSTORE" --spend_key "$SPEND_KEY_HEX"`).

Keep PINs and keys out of command-line arguments and shell history where you can; load them from a secret store in Ruby.

## Handle API errors

Mixin API failures raise subclasses of [`MixinBot::APIError`](../../lib/mixin_bot/errors.rb):

```ruby
begin
  api.create_safe_transfer(members: recipient_id, asset_id: asset_id, amount: '0.01', trace_id: trace_id)
rescue MixinBot::RateLimitError => e
  sleep(e.retry_after || 60) # throttle? is true: slow down every caller, then retry
rescue MixinBot::APIError => e
  warn "code=#{e.code} request_id=#{e.request_id} retryable=#{MixinBot.retryable?(e)}"
end
```

- `MixinBot.retryable?(error)` is the retry decision for API and transport errors. Retry a rate limit only after backing off; `RateLimitError#retry_after` is set when the server sends the header.
- A retryable transport error does not prove that a write failed. Reconcile transfers by trace id before sending again.
- Local validation raises `MixinBot::ArgumentError`, and the billing preflight raises `InsufficientAppBillingError`; neither is an `APIError`. Both are `MixinBot::Error` subclasses, so `rescue MixinBot::Error` catches them alongside API failures. `API#decrypt_message` raises `MixinBot::DecryptionError` (also a `MixinBot::Error`, via `ArgumentError`) for a malformed payload, a message addressed to another session, or a ciphertext that fails authentication; those are data-driven and not retryable, so record and discard the message instead of retrying it.

## Find a method

`mixinbot list [FILTER]` lists callable API methods with their Ruby module, and `mixinbot schema -o json` describes the CLI commands. [API_COVERAGE.md](../../API_COVERAGE.md) groups methods by domain with their HTTP paths, and [RubyDoc.info](https://www.rubydoc.info/gems/mixin_bot) has the generated signatures.

## Messaging and Rails

- [Messaging and Blaze](messaging.md): send HTTP or encrypted messages; receive Blaze events.
- [Rails integration](rails.md): Mixin login, message handlers, output polling, a transfer ledger and notifications.

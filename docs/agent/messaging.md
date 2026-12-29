# Messaging and Blaze

Messages are sent over HTTP and received over the Blaze WebSocket. This guide covers the Ruby API: the CLI does not expose messaging or Blaze. Examples use `api = MixinBot.api` after [configuring credentials](../../README.md#quick-start).

## Send a message over HTTP

```ruby
conversation_id = api.unique_uuid(user_id) # deterministic contact conversation id (no API call)

api.send_text_message(conversation_id: conversation_id, data: 'hello')

api.send_app_card_message(
  conversation_id: conversation_id,
  data: {
    title: 'Order shipped',
    description: 'Track your delivery',
    action: 'https://example.com/orders/1',
    icon_url: 'https://example.com/icon.png'
  }
)
```

Each `send_*_message` helper takes one options hash and posts to `/messages`. [message.rb](../../lib/mixin_bot/api/message.rb) defines the full set: `api.send_text_message`, `api.send_post_message`, `api.send_image_message`, `api.send_file_message`, `api.send_sticker_message`, `api.send_contact_message`, `api.send_audio_message`, `api.send_video_message`, `api.send_live_message`, `api.send_location_message`, `api.send_app_card_message`, `api.send_app_button_group_message`, and `api.send_transfer_message`.

- `conversation_id` is the target conversation. For a contact conversation, compute it locally with `api.unique_uuid(user_id)`, read it with `api.conversation_by_user_id(user_id)['data']`, or create it with `api.create_contact_conversation(user_id)`.
- `data` is a String for text-like categories and a JSON-serializable value for structured ones (for example `{ user_id: contact_id }` for a contact message). The helper base64-encodes it and sends it as `data_base64` in the request body.
- `recipient_id`, `quote_message_id`, `representative_id`, and `silent: true` are optional. Pass `message_id:` to choose your own idempotency key; otherwise each call generates a UUID.

Lower-level building blocks: `api.plain_text(options)` and `api.app_card(options)` return a message payload, and `api.send_message(payload)` posts one payload or an array of them. Use `api.recall_message(message_id, recipient_id:, conversation_id:)` to recall a message, `api.acknowledge_message(message_id)` to mark one as read, and `api.acknowledge_messages([{ message_id:, status: 'READ' }, ...])` for batch acknowledgements.

Workers and jobs should send over HTTP this way; a WebSocket is only needed to receive.

## Send and decrypt encrypted messages

`api.post_encrypted_messages` resolves each recipient's sessions, encrypts per session, and retries once when the server reports stale sessions:

```ruby
# Uses a built-in per-API in-memory MixinBot::SessionStore by default:
api.post_encrypted_messages([
  { recipient_id: user_id, category: 'ENCRYPTED_TEXT', data: 'hello' }
])

# Share session state across processes (e.g. Rails.cache):
api.post_encrypted_messages(
  [{ recipient_id: user_id, category: 'ENCRYPTED_TEXT', data: 'hello' }],
  session_store: MixinBot::CacheStoreAdapter.new(Rails.cache, expires_in: 12.hours)
)
```

Sessions are read from `session_store:` (any object with `fetch(user_id)` and `store(user_id, sessions)`) and fetched through `POST /sessions/fetch` on a cache miss. Without a store, each `API` instance keeps an in-memory [`MixinBot::SessionStore`](../../lib/mixin_bot/session_store.rb). The response's `data` is an array with the final `state` of every message.

If you manage sessions yourself, [encrypted_message.rb](../../lib/mixin_bot/api/encrypted_message.rb) also exposes `send_encrypted_*_message` helpers (`send_encrypted_text_message`, `send_encrypted_post_message`, `send_encrypted_image_message`, `send_encrypted_data_message`, `send_encrypted_sticker_message`, `send_encrypted_contact_message`, `send_encrypted_audio_message`, and `send_encrypted_video_message`).

### Decrypt an incoming encrypted message

```ruby
begin
  plaintext = api.decrypt_message(data_base64)
rescue MixinBot::DecryptionError => e
  # Malformed header, addressed to another session, or failed authentication.
  # Data-driven and non-retryable: log and discard instead of retrying.
  warn "could not decrypt message: #{e.message}"
end
```

## Receive with Blaze

Blaze (`wss://blaze.mixin.one`) pushes inbound messages, transfer notifications, and message receipts as gzip-compressed JSON frames. Session credentials are enough to connect. Every processed message must be acknowledged with `api.acknowledge_message_receipt(message_id)`; unacknowledged messages are delivered again.

Each decoded frame is a Hash with `action` (for example `"CREATE_MESSAGE"`) and `data`. For a message, `data` holds `message_id`, `conversation_id`, `user_id` (the sender), `category`, and the base64 `data_base64` payload. A reply to `LIST_PENDING_MESSAGES` carries an array in `data` instead.

### Managed loop: `MixinBot::Blaze::Reactor`

Blaze is opt-in: add `gem 'async-websocket', '~> 0.30'` to your `Gemfile` and `require 'mixin_bot/blaze'` (also required automatically by `api.blaze` and the Puma plugin). The reactor runs a serial `Async` task on the calling thread (blocking until `#stop` is called from another thread): it connects, requests pending messages, and dispatches handlers one at a time rather than in concurrent fibers, so per-thread resources such as ActiveRecord connections are not shared across concurrent fibers. Callers that need thread or process isolation run `reactor.run` in a dedicated thread or child process (as the Puma plugin does in `:async` and `:fork` modes):

```ruby
require 'mixin_bot/blaze'

handler = ->(envelope) { puts envelope.dig('data', 'category') }

reactor = MixinBot::Blaze::Reactor.new(
  handler:,
  ack_policy: :after_handler,
  keepalive_interval: 30, # default: 30s
  connect_timeout: 10     # default: 10s (connect phase only; reads never time out)
)
reactor.run   # blocks the calling thread
# ...
reactor.stop  # callable from another thread
```

- `ack_policy: :on_receipt` (the default) acknowledges before the handler runs, so a crash loses that message. `:after_handler` acknowledges only after the handler returns, and a failed message is delivered again after reconnecting; handlers then need to be idempotent on `message_id`.
- Handler exceptions are logged and do not stop delivery. Dropped connections reconnect with exponential backoff from 1 to 300 seconds; the backoff resets after a connection stays up for at least 120 seconds.
- Receipt confirmations (`ACKNOWLEDGE_MESSAGE_RECEIPT` frames) are consumed by the reactor and never reach the handler.

Pass `api: MixinBot.bot(:shop)` to bind the reactor to a [registered bot](rails.md#multiple-bots). Connections use the client's configured `blaze_host` and `proxy`.

### Route by category: `MixinBot::Blaze::Router`

The router is a handler that dispatches envelopes to classes or callables by category or action. It is loaded by `require 'mixin_bot/blaze'` (for any Ruby app) and also by `require 'mixin_bot/rails'` (so Rails initializers can register routes before Blaze starts):

```ruby
require 'mixin_bot/blaze'

class EchoHandler < MixinBot::Blaze::Router::Base
  def handle
    reply("You said: #{message.data}")
  end
end

router = MixinBot::Blaze::Router.new do
  on 'text', EchoHandler
  on category: 'APP_CARD', handler: ->(message) { puts message.data['title'] }
end

MixinBot.configure { self.blaze_handler = router }
```

Pass `api: MixinBot.bot(:shop)` to bind the router to a [registered bot](rails.md#multiple-bots) instead of the default client.

Routes match in registration order. `'text'` is an alias for `PLAIN_TEXT`; others are `post`, `image`, `data`, `file`, `sticker`, `contact`, `audio`, `video`, `live`, `location`, `transfer`, `snapshot`, `app_card`, `app_button_group`, `buttons`, and `recall`. Raw category names that start with `PLAIN_`, `SYSTEM_`, `APP_`, or `MESSAGE_` are accepted too. Unmatched envelopes are logged and ignored, and handler errors are re-raised so the reactor's ack policy applies.

Handlers are instantiated per message. `message` exposes `data` (decoded payload), `category`, `action`, `user_id`, `conversation_id`, `recipient_id`, `representative_id`, `message_id`, `quote_message_id`, `params`, and `raw`. `reply(content, category: 'PLAIN_TEXT')` answers over the HTTP message API and supports `'PLAIN_TEXT'` and `'PLAIN_POST'`; for richer messages (such as `APP_CARD`), call `api.send_app_card_message` or the other HTTP helpers directly.

### Inside Puma

```ruby
# config/puma.rb
plugin :mixin_blaze
mixin_blaze_mode :fork # default; :async runs the reactor in a Puma thread instead
```

- A `blaze_handler` must be configured, otherwise the plugin logs an error and stays off.
- `:fork` runs the reactor in a supervised child process and stops Puma if that child dies. `:async` runs it in a thread of the Puma process (the master in cluster mode).
- Cluster mode needs `preload_app!`, because the launcher process must load the application code to resolve the handler.
- Stop any standalone Blaze process before enabling the plugin: two connections run handlers twice.

### Manual loops

- `api.blaze` (also aliased as `api.blaze_async`) runs inside `Async` via `async-websocket` and returns a connected `Async::WebSocket::Connection`, or yields and auto-closes it when given a block (`api.blaze { |conn| ... }`). See [examples/blaze.rb](../../examples/blaze.rb).

Outbound helpers (`api.blaze_send_plain_text`, `api.blaze_send_app_card`, etc.) write gzip-compressed binary frames to that connection and flush. For custom frames, `api.ws_message(bytes)` decompresses an inbound frame, `api.write_ws_message(params:, action:)` builds an outbound frame, and `api.list_pending_message` asks for undelivered messages on connect. Keepalive pings (followed by `flush`) and acknowledgement are the caller's job there.

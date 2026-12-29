# Rails integration

`mixin_bot` has no runtime dependency on Rails. Rails apps can use two opt-in pieces:

- **Generators** write application code under the `mixin_bot:` namespace. Rails discovers them when the gem is in the `Gemfile`; nothing needs to be required.
- **The integration layer** adds runtime components: the Blaze router, the outputs poller, the transfer ledger, and the Noticed channel. Load it explicitly in `config/application.rb` **after** `Bundler.require`, because `require 'mixin_bot'` alone never loads it (and `Noticed::Channel` must already be loaded if you use `noticed`).

## Set up

1. Add `mixin_bot` to your `Gemfile`. If you will use Blaze (`mixin_bot:install` runs the `mixin_bot:blaze` generator unless you pass `--skip-blaze`), also add `async-websocket` to your `Gemfile` manually — neither generator modifies the `Gemfile`:

   ```ruby
   # Gemfile
   gem 'mixin_bot'
   gem 'async-websocket', '~> 0.30' # required for plugin :mixin_blaze
   ```

2. Require the Rails integration layer in `config/application.rb` **after** `Bundler.require`:

   ```ruby
   # config/application.rb
   Bundler.require(*Rails.groups)
   require 'mixin_bot/rails'
   ```

3. Run the installer (or individual generators) and migrate:

   ```bash
   bundle install
   rails generate mixin_bot:install   # every component, in the order below
   rails db:migrate
   ```

   Skip components with `--skip-notifications --skip-transfers` or `--skip notifications,transfers`. Every generator except `authentication` produces code that needs `require 'mixin_bot/rails'`; the `authentication` generator's code does not reference this gem at all.

4. Configure the default bot in an initializer. Bot credentials come from the [Mixin Developer Dashboard](https://developers.mixin.one/dashboard); transfers need `spend_key`:

   ```ruby
   # config/initializers/mixin_bot.rb
   MixinBot.configure do
     self.app_id = ENV.fetch('MIXIN_APP_ID')
     self.session_id = ENV.fetch('MIXIN_SESSION_ID')
     self.session_private_key = ENV.fetch('MIXIN_SESSION_PRIVATE_KEY')
     self.server_public_key = ENV.fetch('MIXIN_SERVER_PUBLIC_KEY')
     self.spend_key = ENV['MIXIN_SPEND_KEY'] # Safe transfers only
   end
   ```

   Inside the block, assign with `self.`: it runs via `instance_exec` against the configuration object, so a bare `app_id = ...` only creates a local variable.

5. Start your job backend (for example Solid Queue) for `outputs` and `transfers`, and run `rails mixin_bot:poller` as a long-running process if using `outputs`.

### Components at a glance

| Generator | Provides | Extra requirement |
| --- | --- | --- |
| `mixin_bot:authentication` | OmniAuth "Sign in with Mixin", `User` / `Session` / `Current` models, sessions controller | `omniauth-mixin`, `omniauth-rails_csrf_protection` (added automatically) |
| `mixin_bot:blaze` | `MixinBot::Blaze::Router` initializer, `app/mixin/handlers/text_handler.rb`, `plugin :mixin_blaze` in `config/puma.rb` | `gem 'async-websocket', '~> 0.30'` (add manually to `Gemfile`) |
| `mixin_bot:outputs` | `MixinOutput` receipt model and migration, `app/mixin/processors/deposit_processor.rb` | Job backend + `rails mixin_bot:poller` process |
| `mixin_bot:transfers` | `MixinTransfer` state-machine model and migration, perform/reconcile jobs, `config/recurring.yml` | Job backend + recurring schedule (e.g. Solid Queue) |
| `mixin_bot:notifications` | `deliver_by :mixin` Noticed channel + example `PaymentReceivedNotification` | `noticed` (added automatically) |

## Sign in with Mixin

`rails generate mixin_bot:authentication` adds "Sign in with Mixin" through [omniauth-mixin](https://github.com/an-lee/omniauth-mixin), modeled on Rails' own `authentication` generator.

- **Generated:** an OmniAuth initializer, `User`, `Session`, and `Current` models, `SessionsController`, an `Authentication` concern included into `ApplicationController`, a sign-in view, routes, and the `CreateUsers` and `CreateSessions` migrations. The `Gemfile` gains `omniauth-mixin` and `omniauth-rails_csrf_protection`.
- **Configuration:** set `MIXIN_CLIENT_ID` and `MIXIN_CLIENT_SECRET`, and register `https://<your-host>/auth/mixin/callback` as the OAuth redirect URL. The app boots without them; a sign-in attempt raises an error that names the missing variables.
- **Identity only:** the OAuth exchange establishes who the user is. `User.find_or_create_by_mixin_auth!` stores the Mixin user id, name, and avatar; access and refresh tokens are never persisted.
- **Sessions:** database-backed, with `Current.user` available after sign-in. Unauthenticated requests redirect to the sign-in page and return afterwards. The request phase is a CSRF-protected POST to `/auth/mixin`.

In an existing app, review conflicts before accepting: the generator writes its own `User`, `Session`, and `Current` models.

## Receive messages

`rails generate mixin_bot:blaze` creates `config/initializers/mixin_bot_blaze.rb`, an example `Mixin::Handlers::TextHandler` in `app/mixin/handlers`, and appends `plugin :mixin_blaze` to `config/puma.rb`. Handlers live in `app/mixin/handlers` as `Mixin::Handlers::*` and are reloaded in development.

Ensure `gem 'async-websocket', '~> 0.30'` is in your `Gemfile`; the Puma plugin loads `mixin_bot/blaze` on boot. Message sending, the handler contract, ack policies, and the Puma plugin are described in [Messaging and Blaze](messaging.md). Without Puma, run `MixinBot::Blaze::Reactor` in a process you supervise and set `blaze_handler` to the router.

## Track incoming transfers

`rails generate mixin_bot:outputs` creates the `mixin_outputs` table, the `MixinOutput` receipt model, and an example `Mixin::Processors::DepositProcessor` in `app/mixin/processors`.

```ruby
class OrderDeposit < MixinBot::Outputs::Processor
  def self.matches?(envelope)
    !envelope.spent? && envelope.memo.to_s.start_with?('ORDER-')
  end

  def process
    Order.settle_by_deposit!(envelope.output_id, envelope.amount)
  end
end
```

- **Polling:** run `rails mixin_bot:poller` as its own long-running process (`rails mixin_bot:poller[shop]` for a [registered bot](#multiple-bots)). It refuses to start without the receipt model. `MIXIN_BOT_POLL_INTERVAL` (seconds, default `5`), `MIXIN_BOT_POLL_ASSET`, `MIXIN_BOT_POLL_MEMBERS` (comma-separated), and `MIXIN_BOT_POLL_THRESHOLD` narrow what it fetches.
- **What it sees:** every output that touches the bot's Safe UTXO set, inbound and outbound, oldest first, up to 500 per cycle. The `(bot_app_id, output_id)` unique index deduplicates across restarts, and the resume position is the highest recorded output `sequence`. With an empty table the first run starts from the bot's oldest output.
- **Processing:** each new output is recorded, then one `MixinBot::Outputs::ProcessingJob` (queue `mixin_outputs`) is enqueued per matching processor, so a job backend such as Solid Queue must be running. Delivery is at-least-once: key side effects on `envelope.output_id`.
- **Envelope:** `amount` (a `BigDecimal`), `asset_id`, `state`, `spent?`, `transaction_hash`, `output_index`, and `sequence` come from the receipt. `memo`, `opponent_id`, and `trace_id` are fetched lazily through one snapshot request per output and stay `nil` when that request fails.

Calling `envelope.memo` inside `matches?` triggers that snapshot request during polling. Prefer predicates on the receipt fields.

## Send tracked transfers

`rails generate mixin_bot:transfers` creates the `MixinTransfer` model with its table, `MixinTransfers::PerformJob` and `MixinTransfers::ReconcileJob`, and a Solid Queue recurring entry in `config/recurring.yml`.

```ruby
transfer = MixinTransfer.create!(
  recipient_id: user_id,
  asset_id: 'ASSET_UUID',
  amount: '1.5',
  memo: 'payout',
  trace_id: SecureRandom.uuid
)
```

Creating a record enqueues the Safe pipeline. The sender needs `spend_key`, and `trace_id` is unique per record.

| State | Meaning |
| --- | --- |
| `pending` | Created; the pipeline has not been submitted. |
| `broadcast` | Submitted; the transaction hash is stored when the network returned it. |
| `confirmed` | Terminal. Reached when the submission response carries a transaction hash, or when reconciliation finds the trace's snapshot. |
| `failed` | Terminal. The API rejected the transfer or a multisig request was revoked; it is not retried. |
| `reconciling` | A network error made the outcome unknown, or a Safe multisig request is awaiting co-signers/confirmation. `ReconcileJob` (every 5 minutes) confirms from the trace snapshot or sends again with the same trace id; transient API failures and UTXO-drift payload mismatches keep it reconciling, while a revoked request marks it failed. |

Use `transfer.perform!`, `transfer.reconcile!`, and `MixinTransfer.reconcile_pending!` to drive records manually. `perform!` is a no-op for confirmed transfers and raises for failed ones. If `config/recurring.yml` already exists, add the reconcile entry from `rails generate mixin_bot:transfers --help` yourself.

For a direct send without a ledger, use [`create_safe_transfer`](cookbook.md#send-a-safe-transfer).

## Notify users

`rails generate mixin_bot:notifications` adds the `noticed` gem and an example notification in `app/notifications`. Delivery goes over the HTTP message API with the default bot's credentials:

```ruby
class PaymentReceivedNotification < Noticed::Notification
  deliver_by :mixin # or: deliver_by :mixin, bot: :shop

  param :amount

  def mixin_recipient
    recipient.mixin_user_id
  end

  def mixin_message
    { category: 'PLAIN_TEXT', content: "Payment received: #{params[:amount]}" }
  end
end
```

`mixin_message` returns `{ category: 'PLAIN_TEXT' | 'PLAIN_POST', content: }` or `{ category: 'APP_CARD', card: { title:, description:, action:, ... } }`. The recipient is `mixin_recipient`, or the recipient record's `mixin_user_id` when that method is absent. The channel only loads when `Noticed::Channel` is defined before `require 'mixin_bot/rails'`.

## Multiple bots

The default bot is the global `MixinBot.configure` configuration. Register additional bots by name; each gets its own client, and its configuration is frozen after registration.

```ruby
MixinBot.register_bot :shop,
                      app_id: ENV.fetch('SHOP_APP_ID'),
                      session_id: ENV.fetch('SHOP_SESSION_ID'),
                      session_private_key: ENV.fetch('SHOP_SESSION_PRIVATE_KEY'),
                      server_public_key: ENV.fetch('SHOP_SERVER_PUBLIC_KEY'),
                      spend_key: ENV['SHOP_SPEND_KEY']

MixinBot.bot(:shop).me          # raises KeyError for an unknown name
MixinBot.bot_by_app_id(app_id)  # nil when no bot has that app id
```

Reference a named bot wherever a component accepts one: `MixinBot::Blaze::Router.new(api: MixinBot.bot(:shop))`, `MixinBot::Blaze::Reactor.new(handler:, api: MixinBot.bot(:shop))`, `rails mixin_bot:poller[shop]`, `bot_app_id:` on a `MixinTransfer` (the default bot when `nil`), and `deliver_by :mixin, bot: :shop`.

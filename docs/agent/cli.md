# `mixinbot` CLI guide

The `mixinbot` executable is installed with the gem (built on stdlib `OptionParser` with no extra runtime dependencies). From a source checkout, run the same commands with `bundle exec ruby bin/mixinbot`. Examples read the keystore path from `$KEYSTORE`.

## Discover commands and methods

```sh
mixinbot help
mixinbot help transfer
mixinbot schema -o json
mixinbot list transfer --limit 10 --offset 0 --fields name,owner -o json
mixinbot utils list --limit 10 -o json
```

- `schema` auto-generates its document directly from the `CLIRunner` declarations ([cli/schema.rb](../../lib/mixin_bot/cli/schema.rb)). The document lives under `.data`: `.data.commands[]` contains `name`, `description`, `mutating`, `args` (positional arguments and every declared option with `type`, `required`, `default`, `enum`, `aliases`, `description`), `output_fields`, and `global_args`; `.data.errors[]` lists error kinds. `mutating` is informational — nothing blocks a mutating call.
- `help COMMAND` prints the command's description, usage examples, and option flags.
- `list` and `utils list` filter by case-insensitive substring and return `.data.items` with `total`, `limit`, and `offset`. The default limit is 100; raise `--offset` to page through. `list` items are `{name, owner}`; `utils list` items are `{name}`.
- To call an API method, find its name with `list` and read its definition under `lib/mixin_bot/api/` for arguments and side effects.

## Global options

| Option | Alias | Default | Purpose |
| --- | --- | --- | --- |
| `--apihost HOST` | `-a` | `api.mixin.one` | Override the Mixin API host |
| `--proxy URL` | — | none | HTTP or HTTPS proxy URL (overrides keystore `"proxy"`) |
| `--output FORMAT` | `-o` | `pretty` (TTY) / `json` (piped) | Output format: `pretty`, `json`, or `yaml` |
| `--pretty` / `--no-pretty` | `-r` | `true` | `--no-pretty` selects `json` output in a terminal |

## Commands

| Command | Effect |
| --- | --- |
| `call METHOD [ARGS]` | Invokes an `API` method. Reads or writes, depending on the method. |
| `api PATH` | Signed `GET`, or `POST` with `-m POST`. |
| `list`, `utils list`, `schema`, `help`, `version` | Discovery. No network access. |
| `pay` | Builds a payment URL locally. No network access. |
| `transfer USER_ID` | Submits a Safe transfer. Moves funds. |
| `authcode` | Approves an OAuth authorization for another app via Blaze (requires optional `gem 'async-websocket', '~> 0.30'`). |
| `verifypin PIN` | Verifies a PIN. |
| `encrypt PIN` | Encrypts a PIN locally. No network access. |
| `updatetip PIN` | Broken: fails with `invalid public key`. Use the Ruby API; see the [cookbook](cookbook.md#oauth-pin-and-registration). |
| `saferegister` | Registers the user on the Safe network. |
| `utils call METHOD`, `unique`, `generatetrace`, `decodetx`, `nftmemo`, `rsa`, `ed25519` | Local utilities. No network access. |
| `legacy-transfer USER_ID`, `safetransfer USER_ID` | Deprecated. Use `transfer`. |

When the optional external `mixin` binary is present on `PATH`, the CLI also registers an experimental `node` subcommand (`listallnodes`, `mint`).

Methods that need a live connection or a file (`blaze`, `blaze_async`, `upload_attachment`) are excluded from `call`. Use the Ruby API for them.

## Credentials

Commands marked `-k` take a JSON file path or inline JSON. Prefer a file: inline JSON puts secrets in shell history and process lists.

```json
{
  "app_id": "APP_UUID",
  "session_id": "SESSION_UUID",
  "session_private_key": "SESSION_PRIVATE_KEY",
  "server_public_key": "SERVER_PUBLIC_KEY"
}
```

`client_id`, `private_key`, and `pin_token` are accepted as aliases of `app_id`, `session_private_key`, and `server_public_key`. Add `spend_key` for transfers, `client_secret` for OAuth token exchange, and `pin` for `authcode`. A keystore exported with `spend_private_key` needs that value under `spend_key`.

- `api`, `transfer`, `authcode`, `encrypt`, `verifypin`, `updatetip`, and `saferegister` require `-k`.
- `call` also runs without `-k`, which works for local/unauthenticated `API` methods (for example `chain_name` or `safe_pay_url`). Authenticated endpoints fail with `kind: "auth"`.
- A keystore may set `"api_host"` and `"proxy"`. `--apihost` and `--proxy` override them. Only `http` and `https` proxy URLs are accepted.

## Call the API or a utility

```sh
mixinbot call me -k "$KEYSTORE" --data-only -o json
mixinbot call user USER_UUID -k "$KEYSTORE" --data-only -o json
mixinbot api /me -k "$KEYSTORE" --no-data-only -o json
mixinbot api /users/fetch -k "$KEYSTORE" -m POST -d '["USER_UUID"]' -o json
mixinbot utils call unique_uuid USER_UUID OTHER_USER_UUID -o json
```

- `call` passes positional arguments as Strings and `-d` as a JSON **object of keyword arguments**. Use Ruby when a method needs an array, a hash, or a block as a positional argument.
- `api PATH` sends `GET` with `-p key:value` (or `key=value`) query parameters. With `-m POST`, `-d` is a JSON object or array body. `-t` overrides the access token.
- `--data-only` on `call` (off by default), and `api` (on by default), replace the Mixin envelope with its `data` field when present. `--no-data-only` keeps the full Mixin envelope. The CLI's own `status`, `command`, `data` wrapper stays in both cases in structured output modes.
- `call create_user` checks the app's billing credit first and ends with `kind: "billing"` when it is too low. `--force` skips the check unless `-d` sets `"force"` itself. The new user's private key is returned next to the Mixin envelope, so omit `--data-only`: that flag keeps only the envelope's inner `data` and drops the key. Treat the output as a secret.

## Transfers

`transfer` runs the Safe pipeline. See [Send a Safe transfer](cookbook.md#send-a-safe-transfer) for the `--dry-run` preview step and safety checks.

## Parse output and failures

Pass `-o json` in scripts. `--output` takes `pretty`, `json`, or `yaml`; without it a terminal gets `pretty` and redirected stdout gets `json`. `--no-pretty` selects JSON in a terminal. In interactive TTY `pretty` mode, network commands print plain progress lines (e.g. `GET /me...`) to stderr; set `MIXINBOT_NO_SPINNER=1` to suppress them (they are already suppressed in structured output or piped mode).

Successful commands write one document to **stdout**:

```json
{"status":"ok","command":"call","data":{"user_id":"USER_UUID"}}
```

Handled errors exit with status `1` and write to **stderr**:

- **Structured output mode** (`-o json`, `-o yaml`, `--no-pretty`, or redirected stdout) writes a JSON error object to stderr:

  ```json
  {"status":"error","error":{"kind":"unsupported","message":"unknown or unsupported API method: unknown_method (run `mixinbot list`)","hint":"mixinbot list"}}
  ```

- **Interactive `pretty` mode** (default in a TTY) writes plain text `Error: <message>` to stderr.

`kind` is one of `invalid_args`, `auth`, `not_found`, `rate_limit`, `api_error`, `unsupported`, `conflict`, `billing`, `internal` (note: `MixinBot::ConflictError` currently maps to `api_error`). API errors also carry `code` and `request_id`, and rate limits add `"throttle": true`.

Check the exit status before parsing. Option-parsing errors and unhandled exceptions (including connection failures) print plain text to stderr, and progress or deprecation notices share stderr with any error output. On `rate_limit`, pause every caller; on a failed write, reconcile by trace id before retrying.

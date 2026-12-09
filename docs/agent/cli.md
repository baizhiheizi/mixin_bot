# `mixinbot` CLI guide

The `mixinbot` executable is installed with the gem. From a source checkout, run the same commands with `bundle exec ruby bin/mixinbot`. Examples read the keystore path from `$KEYSTORE`.

## Discover commands and methods

```sh
mixinbot help
mixinbot help transfer
mixinbot schema -o json
mixinbot list transfer --limit 10 --offset 0 --fields name,owner -o json
mixinbot utils list --limit 10 -o json
```

- `schema` describes the built-in commands. The document is under `.data`: `.data.commands[]` has `name`, `mutating` and `args`; `.data.errors[]` lists error kinds. It summarizes each command's arguments and does not list every option, and `mutating` is informational: nothing blocks a mutating call.
- `help COMMAND` is the complete option list for one command.
- `list` and `utils list` filter by case-insensitive substring and return `.data.items` with `total`, `limit` and `offset`. The default limit is 100; raise `--offset` to page through. `list` items are `{name, owner}`; `utils list` items are `{name}`.
- To call an API method, find its name with `list` and read its definition under `lib/mixin_bot/api/` for arguments and side effects.

## Commands

| Command | Effect |
| --- | --- |
| `call METHOD [ARGS]` | Invokes an `API` method. Reads or writes, depending on the method. |
| `api PATH` | Signed `GET`, or `POST` with `-m POST`. |
| `list`, `utils list`, `schema`, `help`, `version` | Discovery. No network access. |
| `pay` | Builds a payment URL locally. No network access. |
| `transfer USER_ID` | Submits a Safe transfer. Moves funds. |
| `authcode` | Approves an OAuth authorization for another app. |
| `verifypin PIN` | Verifies a PIN. |
| `encrypt PIN` | Encrypts a PIN locally. No network access. |
| `updatetip PIN` | Broken: fails with `invalid public key`. Use the Ruby API; see the [cookbook](cookbook.md#oauth-pin-and-registration). |
| `saferegister` | Registers the user on the Safe network. |
| `utils call METHOD`, `unique`, `generatetrace`, `decodetx`, `nftmemo`, `rsa`, `ed25519` | Local utilities. No network access. |
| `legacy-transfer USER_ID`, `safetransfer USER_ID` | Deprecated. Use `transfer`. |

Methods that need a live connection or a file (`start_blaze_connect`, `blaze`, `blaze_async`, `upload_attachment`) are not callable through `call`. Use the Ruby API for them.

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

`client_id`, `private_key` and `pin_token` are accepted as aliases of `app_id`, `session_private_key` and `server_public_key`. Add `spend_key` for transfers, `client_secret` for OAuth token exchange, and `pin` for `authcode`. A keystore exported with `spend_private_key` needs that value under `spend_key`.

- `api`, `transfer`, `authcode`, `encrypt`, `verifypin`, `updatetip` and `saferegister` require `-k`.
- `call` also runs without `-k`. The executable then holds no credentials and the request ends with `kind: "auth"`.
- A keystore may set `"proxy"`. The `--proxy` option overrides it. Only `http` and `https` proxy URLs are accepted.
- `-a` / `--apihost` selects another API host than `api.mixin.one`.

## Call the API or a utility

```sh
mixinbot call me -k "$KEYSTORE" --data-only -o json
mixinbot call user USER_UUID -k "$KEYSTORE" --data-only -o json
mixinbot api /me -k "$KEYSTORE" --no-data-only -o json
mixinbot api /users/fetch -k "$KEYSTORE" -m POST -d '["USER_UUID"]' -o json
mixinbot utils call unique_uuid USER_UUID OTHER_USER_UUID -o json
```

- `call` passes positional arguments as Strings and `-d` as a JSON **object of keyword arguments**. Use Ruby when a method needs an array, a hash or a block as a positional argument.
- `api PATH` sends `GET` with `-p key:value` query parameters. With `-m POST`, `-d` is a JSON object or array body. `-t` overrides the access token.
- `--data-only` on `call`, and `api` by default, replace the Mixin envelope with its `data` field when there is one. `--no-data-only` keeps the envelope. The CLI's own `status`, `command`, `data` wrapper stays in both cases.
- `call create_user` checks the app's billing credit first and ends with `kind: "billing"` when it is too low. `--force` skips the check unless `-d` sets `"force"` itself. The new user's private key is returned next to the Mixin envelope, so do not add `--data-only`: that flag keeps only the envelope's inner `data` and drops the key. Treat the output as a secret.

## Transfers

`transfer` runs the Safe pipeline. See [Send a Safe transfer](cookbook.md#send-a-safe-transfer) for the preview step and the checks to make first.

## Parse output and failures

Pass `-o json` in scripts. `--output` takes `pretty`, `json` or `yaml`; without it a terminal gets `pretty` and redirected stdout gets `json`. `--no-pretty` selects JSON in a terminal, and `MIXINBOT_NO_SPINNER=1` turns off progress spinners.

Successful commands write one document to **stdout**:

```json
{"status":"ok","command":"call","data":{"user_id":"USER_UUID"}}
```

Errors that the CLI handles exit with status 1 and write JSON to **stderr**, in every output format:

```json
{"status":"error","error":{"kind":"unsupported","message":"unknown or unsupported API method: foo (run `mixinbot list`)","hint":"mixinbot list"}}
```

`kind` is one of `invalid_args`, `auth`, `not_found`, `rate_limit`, `api_error`, `unsupported`, `conflict`, `billing`, `internal`. API errors also carry `code` and `request_id`, and rate limits add `"throttle": true`.

Check the exit status before parsing. Thor usage errors and unhandled exceptions (including connection failures) print plain Ruby or Thor text instead, and progress or deprecation notices share stderr with the error JSON. On `rate_limit`, pause every caller; on a failed write, reconcile by trace id before retrying.

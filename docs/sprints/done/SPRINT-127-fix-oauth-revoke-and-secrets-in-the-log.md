---
id: SPRINT-127
title: "Fix: an agent can revoke its token and the log hides every secret parameter"
slug: fix-oauth-revoke-and-secrets-in-the-log
status: done
priority: 40
created_at: 2026-12-26
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [bug, oauth, logs, security]
---

# SPRINT-127 — Fix: an agent can revoke its token and the log hides every secret parameter

## Objetivo

An agent connected through OAuth, registered before or after this sprint, can end its own token at `/oauth/revoke`. A developer who runs the server at `debug` no longer finds the signing secret of a webhook, nor a client secret, in the `Parameters:` lines.

## Contexto

Two defects found while running SPRINT-122 and SPRINT-123, older than both. Code read at `dev` a1adcf7; paths are relative to `tejente/`.

- **A. `/oauth/revoke` always fails.** `apps/tejente_web/lib/tejente_web/oauth/clients.ex` creates every client with `public_revoke: true` but `supported_grant_types: ["authorization_code", "refresh_token"]`. `Boruta.Oauth.Revoke.token/1` authorizes the client with `grant_type: "revoke"`, so `Client.grant_type_supported?/2` is false and the answer is `400 unsupported_grant_type`. `MetadataController` announces the endpoint as `revocation_endpoint`. No test calls it: `revocation_test.exs` covers only the revocation from the web (`RevokeConnection`). Found by reading; the red test of step 1 is the reproduction.
- **B. The parameter filter misses secrets.** `config :phoenix, filter_parameters` (`config/config.exs`) matches by substring of the key, case sensitive. Run on 2026-12-26 with the list of today, `Phoenix.Logger.filter_values/2` leaves `params.delivery.secret` (`events/subscribe`) and `client_secret` in clear. Phoenix prints that line at `debug`; production logs at `info`.

Review of the other parameters the web takes: passwords, PINs, codes, tokens, the CSRF token and `secret_value` (AI key, mail password, pasted secret) are already hidden. `client_assertion` (the signed credential of a confidential client, which this server refuses) is not.

What Boruta does on a revocation, read in `deps/boruta`: the token is found by its access or its refresh value, and `revoked_at` is set on its row, which closes both. An unknown token answers 200 (RFC 7009).

## Alcance

### Dentro

- [x] A: a client registered from now on can revoke its token, by the access or by the refresh value.
- [x] A: the clients that already exist can too, through a data migration in `apps/tejente_accounts/priv/repo/migrations/`.
- [x] B: `secret` and `client_assertion` are in the filter, and the entries that `secret` makes redundant are removed (`secret_value`).
- [x] SPEC: a new R-id for the revocation by the agent, next to OA8; OA6 (what a client is registered with) and OA9 (the list of filtered parameters) updated; `docs/SPEC_INDEX.md` if the range of R-ids changes.

### Fuera

- Closing the whole connection from `/oauth/revoke`, or showing it as disconnected on the web.
- Checking that the token belongs to the client that revokes it: Boruta does not, and whoever calls already holds the token.
- Offering `revoke` as a grant to clients: `grant_types` of the registration and of the metadata stay the same.
- Tokens that travel in the path of an address (`/invitations/:token`, `uploads`, `downloads`, `diagrams`): the filter does not reach the path.
- The values Ecto prints with its queries at `debug`, already accepted in `acceptance_test.exs`.
- The addresses of webhooks and entities (`url`, `webhook_url`): they are addresses, not secrets.

## Plan de implementación

1. A, tests in `apps/tejente_web/test/tejente_web/oauth/revocation_test.exs`, seen red: connect through `OAuthFlow`, post to `/oauth/revoke`, and check both values of the token.
2. A: add `"revoke"` to `supported_grant_types` in `oauth/clients.ex` and correct its `@moduledoc`.
3. A: migration that adds `revoke` to the rows of `oauth_clients` with `public_revoke = true` that lack it. The column is `varchar(255)[]`, so the value needs its cast. `down` does nothing: the earlier code ignores the extra value. Test of the migration first, following `apps/tejente_networks/test/tejente/networks/postgres/onboarding_migration_test.exs`; then `mix ddd.check_migrations --lock`.
4. B, test seen red: a real `events/subscribe` with a known secret at `debug`, and the rest of the parameters through `Phoenix.Logger.filter_values/1` with the configuration of the application; then the change in `config/config.exs`.
5. SPEC and index.

## Decisiones ya tomadas

User, 2026-12-26:
- `/oauth/revoke` closes only the token it is given (its access and its refresh value), not the whole connection. Accepted with it: the web still shows the agent as connected, and an access token issued before the last refresh lives until it expires, 1 hour at most.

Settled while planning:
- Existing clients are covered by a migration and not by a check at each request: Boruta reads the grant from the row.
- Boruta keeps the clients it has read in the memory of each server, with no expiry: an old client gets the grant when the server restarts with the new version, which is how a release is installed.
- A client registered by the old version after the migration ran and before it stopped stays without the grant. Accepted: revoking fails for it as today, and the person can disconnect it from the web.
- The filter stays a list of what is hidden, not of what is shown. `secret` also hides harmless keys such as `secretId`: accepted.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A: a newly registered client that posts its access token to `/oauth/revoke` gets 200; afterwards that access token gets 401 on the MCP and its refresh token gets 400 on `/oauth/token` — test in `revocation_test.exs`.
  - `revocation_test.exs` «OA10 an agent revokes its token by the access value»: red with 400, green.
- [x] A: the same result when it posts the refresh token with `token_type_hint=refresh_token` — test in the same file.
  - `revocation_test.exs` «OA10 an agent revokes its token by the refresh value»: red with 400, green.
- [x] A: an unknown token answers 200, and an unknown client does not — test in the same file.
  - `revocation_test.exs` «OA10 an unknown token answers 200, and an unknown client does not» (401 `invalid_client`, the token keeps working): green.
- [x] A: revoking leaves working the token of another agent of the same person and the token of the same agent in another network — test in the same file.
  - `revocation_test.exs` «OA10 revoking leaves the person's other agents, and the same agent in another network»: green.
- [x] A: after the migration, a row with `{authorization_code,refresh_token}` and `public_revoke = true` has `revoke` once, also when it runs twice; a row that already had it and a row with `public_revoke = false` do not change — test of the migration.
  - `oauth_revoke_migration_test.exs` (runs it twice by going down, which does nothing, and up): red, green.
- [x] A: the registration still answers `grant_types: ["authorization_code", "refresh_token"]` and refuses `revoke` as a requested grant, and `/oauth/token` with `grant_type=revoke` answers `unsupported_grant_type` — tests in `server_test.exs`.
  - `server_test.exs`: `grant_types: ["revoke"]` and `["authorization_code", "revoke"]` refused, `grant_type=revoke` on `/oauth/token` answers `unsupported_grant_type`, the registration and metadata assertions unchanged. Guards: green before and after.
- [x] B: the log at `debug` of an `events/subscribe` has a `Parameters:` line with `delivery`, and no `Parameters:` line has the secret sent — test with captured log.
  - `log_filter_test.exs` «the log at debug of an events/subscribe does not hold the signing secret»: red (the secret was in the `Parameters:` line), green.
- [x] B: `secret`, `client_secret`, `client_assertion` and `secret_value` come out as `[FILTERED]`, nested ones too, and `url`, `name` and `method` stay readable — test over the configuration of the application.
  - `log_filter_test.exs` «every secret parameter is filtered, nested ones too»: red (`secret`, `client_secret`, `client_assertion` in clear), green.
- [x] The first two criteria of A and both of B fail on the code before the fix — output in the PR.
  - Red output in the log below (no pull request: the work is local).
- [x] `docs/SPEC.md` has the new R-id with the name of its test, and OA6 and OA9 describe the new behaviour — review of the diff.
  - `SPEC.md`: OA10 new with its tests, OA6 and OA9 updated; `SPEC_INDEX.md` OA1–10.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test --stale
MIX_ENV=test mix ddd.check_migrations
scripts/verify_boundaries.sh
```

The tests need the Postgres of the project. Never start Docker or OrbStack on the user's machine: if the database is not reachable, the CI of the PR runs them, and the PR says so.

## Riesgos y límites

- What could break: a filter too wide makes the development log less useful; the test of the readable keys guards it.
- Not to be touched: `RevokeConnection`, the revocation from the web, and applied migrations.
- Migration: yes, data only, on `oauth_clients`, with no schema change. The earlier version works with the migrated rows, so going back needs no undo.
- Public API: `/oauth/revoke` goes from a 400 to the 200 the metadata already announces.
- The branch `feat/sprint-122-to-126`, not merged on 2026-12-26, ends a webhook when its connection has no live token (MC36). Once both are on `dev`, a revocation also ends the webhooks of the agent; if an access token from before the last refresh is still valid, they end when it expires. That branch also edits `config/config.exs`, in other lines.

## Registro de ejecución

> Filled in by the orchestrator/executor. Do not edit by hand while planning.

- Start: 2026-12-26T13:25:33+01:00
- Branch: feat/sprint-127-to-129 (one local branch for SPRINT-128, 127 and 129, asked for by the user)
- Worktree: /Users/ricardo/Documents/Repos/Tejente/tejente-repos/tejente-SPRINT-127-129
- Executor agent: sprint-executor
- PR: none (local work; `auto_merge` does not apply)
- CI: pending: nothing was pushed
- Review:
- Merge (commit):
- End:
- Commits: `de7fc84` (revocation), `49e6fc7` (filter), `19f78f1` (SPEC, index, ADR-124 note).

### Red before the fix

Outputs in `/private/tmp/claude-501/s/613657347182/scratchpad/SPRINT-127/` (`red.txt`, `red-revocation.txt`, `red-migration.txt`):

- `/oauth/revoke` answered 400 where 200 was expected: the OA10 tests (access value, refresh value, unknown token, isolation), `MC36 ... /oauth/revoke ends its webhook` and `MC39 ... ends its stream`.
- Migration: the row `old` kept `{authorization_code,refresh_token}`.
- Log: the `Parameters:` line of `events/subscribe` held the secret; `filter_values` left `secret`, `client_secret` and `client_assertion` in clear.
- In `red.txt` two revocation tests failed with `no PIN mail` instead: the limit of 10 PINs an hour for one address. The setup of `revocation_test.exs` now empties `accounts.oauth_pins`; `red-revocation.txt` is the run after that.

### Checks

- `mix format --check-formatted`: ok. `mix compile --force --warnings-as-errors`: ok. `mix credo --strict`: no issues. `scripts/verify_boundaries.sh`: ok. `MIX_ENV=test mix ddd.check_migrations`: no issues (the lock gains only `20261226130000`).
- `log_filter_test.exs` with the OAuth tests, seeds 1, 2, 3, 42 and 999: 43 passed each.
- `mix test --stale` from the umbrella root: every failure is the missing S3 server (`localhost:8333`). shared 23, contracts 3, event_bus 36, accounts 250, networks 285 passed; knowledge 2596/2598 with 122 invalid; web 2339/2345 with 7 invalid. The 8 failures and the invalid tests are S3 suites.
- Not run: `scripts/verify.sh` in full, the S3 tests and `outbox_e2e` (excluded by default). The S3 tests are pending on CI.
- No change of texts, so no `gettext.check`.

### Notes

- MC36 and MC39: a revocation by the agent sets `revoked_at` on the token, so when the connection has no other live token its webhook and its open streams end. The MC36 test gave the client the grant by hand (`let_revoke`): removed, the registration gives it now. One MC39 test added for the stream.
- No new ADR; ADR-124 has a note where it said revocation failed.

### Review

Independent review of 4bcc5e6..c0c96de: no blockers, no fix round. The failures of the `--stale` run above were the
S3 tests, run without a server: with `TEJENTE_TEST_S3=off` the full suites pass (knowledge 2596, web 2339, accounts
250; no failure, none invalid). The S3 tests stay pending on CI. Left open, minor:

- The filter is case sensitive: a parameter named `clientSecret` would not be hidden. There is none today.
- End: 2026-12-26T14:05:51+01:00

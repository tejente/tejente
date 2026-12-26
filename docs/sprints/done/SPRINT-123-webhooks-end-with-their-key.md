---
id: SPRINT-123
title: "Fix: the webhooks of an agent end when its key is revoked or loses the permission"
slug: webhooks-end-with-their-key
status: done
priority: 89
created_at: 2026-12-25
depends_on: [SPRINT-122]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [bug, mcp, webhooks, security]
---

# SPRINT-123 — Fix: the webhooks of an agent end when its key is revoked or loses the permission

## Objetivo

When a key or an OAuth connection is revoked, expires or loses the permission of an event, the webhooks subscribed with it stop, so cutting off an agent also cuts off what it is sent.

## Contexto

Found when planning SPRINT-122 by reading the code at `dev` 5d850ef; not reproduced. Case `case_509ce808-456f-49c7-90c0-4949c9df7bc6`, planning work `work_4815f2a7-3ca5-4a01-806e-36ea0398dd69`. Paths are under `tejente/`.

- A webhook subscription keeps its network and member, not the key that made it (`knowledge.event_subscriptions`, `TejenteWeb.Mcp.WebhookStore`). A delivery rebuilds a session without an actor, and `TejenteWeb.Mcp.Events.key_allowed?/2` then answers true.
- So after a key is revoked, its webhooks go on while the person is a member and sees the area. They live up to 7 days without a refresh, or for ever when the client asked for `ttlMs: null`.
- What leaks is `type`, `area`, the id of the claim, document, handoff or work, and a summary made of type and area. Never the content.
- Removing the member, or taking their access to the area, already ends it.
- The extension says the server should check permissions again and end the subscription with a signed `terminated` message when access is revoked ([SEP-3415](https://modelcontextprotocol.io/seps/3415-events-extension), Authorization).
- To reuse: `TejenteWeb.Listen.key/3` gives the actor a key or an OAuth connection is now, with its current permissions, or `:error` when it no longer stands (MC18). The library asks `authorize_event_subscription` before each read and sends `terminated` when it is refused.
- Decisions to respect: ADR-112 (lease, guarded writes, a database that does not answer is not a refusal), ADR-034 (permissions of a key), ADR-046.

## Alcance

### Dentro

- An expand migration: `knowledge.event_subscriptions` gets the id of the key or connection and the id of its user, both nullable.
- `events/subscribe` writes them, also when it refreshes a subscription that is already there. The last key that subscribed or refreshed is the one that counts.
- Before each read, a delivery asks for the key as it is now. A key that no longer stands, or without the permission of that event, ends the subscription: `terminated` is sent and the row goes.
- If the database does not answer, nothing is posted, the cursor stays and the subscription lives (MC29).
- `docs/SPEC.md` (next free MC id), `docs/SPEC_INDEX.md`, a note in ADR-112 or a new ADR (the next free number), and `docs/FILE_UPLOADS.md` if its text on webhooks changes.

### Fuera

- Rows from before this change, which have no key: they go on as today until their client refreshes them. There is no way to know which key made them.
- A screen or a tool that lists webhook subscriptions.
- Telling the accounts context about subscriptions, or deleting them from the revocation itself.
- The `subscribe` tool and its notices, which are another mechanism.
- Streams already open when the key is revoked: check what happens and write it in the pull request; do not change it here.

## Plan de implementación

1. Tests first, seen red: revoke the key of a live webhook and write an event; the same with an OAuth connection, with a permission taken away and with a key that expires.
2. The migration, and the two columns in `EventSubscriptions` and `WebhookStore`.
3. The refresh. On a live delivery the library writes through `save/2`, which only touches the secret, the cursor and the expiry: the new key must reach both the row and the running delivery.
4. The check in `Events.authorize/3` for deliveries, with the same care for a silent database as `still_visible?/2`.
5. Docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-25: it is done in its own sprint, after the update of the library.
- Settled when planning: the check is made when delivering and not when revoking, so the contexts stay apart and expiry and permissions are covered too. It costs one read by primary key per poll of each webhook (5 s).
- Settled when planning: two agents of one person that ask for the same address, event and arguments share one subscription, as the library derives its id from the person. It follows the last of them that refreshed.
- Settled when planning: old rows are not ended, as that would silence webhooks in use without warning.
- `auto_merge: false`: it touches security and the design of ADR-112.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] After revoking the key, a new event is not posted, the callback gets one signed `terminated` and the row is gone — test. (`webhook_keys_test.exs`: "a revoked key: nothing more is posted, one signed terminated and no row" and "an event written right after the revocation is not posted")
- [x] The same with a revoked OAuth connection, an expired key and a key left without the permission of the event — one test each. ("a revoked connection ends its webhook", "an expired key ends its webhook", "a key left without the permission of the event ends its webhook")
- [x] A key of the same person that did not subscribe is revoked: the webhook goes on — test. ("a key of the same person that did not subscribe is revoked: the webhook goes on")
- [x] Key B refreshes the subscription of key A, on the same server and on another one; revoking A changes nothing and revoking B ends it — tests, with `two_servers.ex` for the second. (same server: "the last key that refreshed is the one that counts", "a refresh that crosses the end of the old key keeps the subscription"; other server, `webhooks_two_servers_test.exs`: "the key that refreshes on the other server is the one that counts", "a refresh on another server that crosses the end of the old key keeps the subscription")
- [x] The accounts database does not answer: nothing is posted, the row stays, and the event arrives once it answers — test. (`webhooks_two_servers_test.exs`: "without an answer of the accounts database nothing is posted and nothing ends"; it stops the accounts repo of the delivering server, so the read raises)
- [x] A row without a key is delivered as before, and gets its key at the next refresh — test. ("a row without a key is delivered as before and gets one at the next refresh")
- [x] `webhooks_two_servers_test.exs` passes with no assertion loosened — review of the diff. (the diff of the file only adds lines: 0 removed; 32 passed)
- [x] The migration only adds nullable columns — `MIX_ENV=test mix ddd.check_migrations`. (two nullable `add` in one `alter`; `ddd.check_migrations: lint, lock, shape, drift, events — no issues`)

## Verificación

```bash
cd tejente
mix test apps/tejente_web/test/tejente_web/mcp
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

## Riesgos y límites

- Ending a good subscription by mistake is worse than ending a bad one a few seconds late: only a clear answer of the database ends it.
- During a rolling update, an old server that refreshes a row does not write the key: the row keeps the one it had until the next refresh on a new server. Say so in the ADR.
- No key, token or secret in logs or crash reports: only ids are stored.
- Migrations, schema or public API changes: one expand migration. To go back, revert the code; the columns may stay.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-25T23:41:44+01:00
- Branch: feat/sprint-122-to-126 (local, shared by the chain SPRINT-122 to SPRINT-126)
- Worktree: tejente-SPRINT-122-126
- Executor agent: sprint-executor
- PR: none (local chain: nothing pushed; what the sprint asks to put in the pull request is below)
- CI: pending, nothing was pushed
- Review: pending
- Merge (commit):
- End:
- Notes / blockers:

### Streams open when the key is revoked

Checked with a throwaway test (not committed): `events/stream` opened with a key, then the key revoked, expired or
left without `knowledge.claim.subscribe`, then an event published. In the three cases the stream still received
`notifications/events/event` with the new claim. A stream keeps the actor of its request, so only the member's
visibility is checked again on each read. Not changed here (out of scope); it is noted in ADR-124 and needs a
change of its own. An OAuth connection was not tried on a stream.

### Decisions of the execution, for review

- **An OAuth connection that was connected again is not ended.** Each consent adds a connection and does not revoke
  the one before, and `Listen.key/3` answers `:error` for the one before. Reusing it as is would have ended good
  webhooks. `Listen.standing_key/3` treats a connection as standing until it is revoked and takes the permissions
  of the client's latest one. `key/3` behaves as before. It does not update `last_used_at`, so a webhook poll does
  not show as use of the agent.
- **The delivery removes the row itself**, only as it was judged (lease and `xmin`), and only then refuses, as the
  library posts `terminated` for any refusal. What the library deletes next is ignored.
- **The new key is written before the library applies the refresh**, and put back if the library refuses it.
- **Cost**: the sprint counted one read by primary key per poll. It is the row, the key and its owner (more for
  OAuth), every 5 s per webhook.

### Evidence

Run on 2026-12-25 and 26, `TEJENTE_TEST_S3=off`, Postgres on 5436. From `tejente/`.

- Red first: `webhook_keys_test.exs` 11 of 12 failed (`column "key_id" does not exist`, `right: :none` instead of
  `terminated`); the one that passed is the other key of the same person, which was already true.
  `webhooks_two_servers_test.exs` 29/32, the 3 new ones failed.
- `mix test apps/tejente_web/test/tejente_web/mcp`: 945 passed, 13 excluded.
- `mix test --stale`: first run 1 failure, `delete_network_rows_test.exs` TN13 (`put/3` required `key_id` in the
  map); fixed without touching the test. Second run: knowledge 9 passed, web 2092 passed, 13 excluded.
- Final, both webhook files after the last change to the tests: 44 passed.
- `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix credo --strict` (no issues),
  `scripts/verify_boundaries.sh`, `MIX_ENV=test mix ddd.check_migrations` (no issues): all pass.
- Not run: `scripts/verify.sh` in full (no S3 server here), the full `mix test`, `outbox_e2e` and the S3 tests.
  `gettext.check` not needed: no texts changed. All of that is pending on CI.

### Risks

- A subscription suspended for failures reads nothing, so its row stays after a revocation until a refresh, its
  expiry or a takeover. Nothing is posted meanwhile.
- Posts of events read before the revocation may be retried until the next read ends the subscription.
- A refresh that arrives just after the old key was judged and the row removed can get "Could not subscribe; try
  again".
- A refresh that the library fails with an exit, or that is refused after the writes were lost (MC27), leaves the
  new key on the row.
  Fix round 1 adds: so does a refused refresh when something else wrote the row in between.
- During a rolling update an old server neither writes nor checks the key.

### Fix round 1

#### Settled while implementing (crux-engine, 2026-12-26)

Both settled by the orchestrator.

| | Doubt | Decision | Evidence | Confidence | What would change it |
|---|---|---|---|---|---|
| 1 | Does a webhook of an OAuth connection whose tokens are all dead go on? | No: with no live token the connection has expired or was revoked, and the webhook ends with `terminated` | The objective of the sprint and MC36 say "revoked, expires"; the connection row has no expiry of its own, so expiry can only be that of its tokens | High | Ricardo wanting webhooks to outlive the tokens on purpose |
| 2 | What with OAuth turned off for the network (`Pilot.enabled?` false)? | Post nothing, keep the row and the cursor, do not end it | The agent is cut off, so it must be sent nothing; it is an instance setting that can be turned on again and the sprint does not name it, so holding is the most reversible reading. API keys are not affected | Medium | Ricardo wanting the switch to end the webhooks |

Live: a token of that client, user and network whose refresh token is neither revoked nor expired, or whose access
token is neither revoked nor expired. A connection revoked while OAuth is off is still ended (an execution choice:
revocation is a clear answer of its own).

**Rotation in boruta 2.3.9** (`oauth/authorization.ex`, refresh grant): the new token is inserted first and the
old refresh token revoked after it, so there is no instant without a live token. The test "a rotated refresh token
keeps the webhook" has a trigger that makes the database refuse the revocation if no other live token exists then.

**The read** is `BorutaTokens.live?/4`, asked through `CheckConnection` with `live_token: true`. It uses the
existing index on `oauth_tokens (client_id, ...)`; no migration was added.

#### Found, not changed

`/oauth/revoke` answers `400 unsupported_grant_type` to the clients `TejenteWeb.OAuth.Clients` registers: they are
not given the `revoke` grant, although the server metadata announces the endpoint. An agent cannot hand back its
token today. The test of that path adds the grant to its client first. It needs a change of its own.

#### Other fixes

- A test for the `ended?` guard. Without the guard it fails (the new row is removed).
- `restore_key` puts the previous key back only if nothing wrote the row since the refused refresh did (`xmin`),
  with a test. The key is now written after a subscription is taken to this server, so that taking it does not
  count as a write.
- SPEC MC36 and ADR-124 no longer say that nothing is posted without the database: retries go on.
- The two crossing-refresh tests wait on a database lock and on the row, not on a 3 s hold.

#### Evidence

- Red first, `webhook_keys_test.exs` 15/20: expired tokens, access token alive then expired, `/oauth/revoke` and
  OAuth off (`right: :none` instead of `terminated`, and a post while off), and the refused refresh that put the
  first key back over a later one. The rotated token and "revoked while off" passed before too.
- `mix test apps/tejente_web/test/tejente_web/mcp`: 953 passed, 13 excluded.
- `mix test apps/tejente_accounts/test/tejente/accounts/oauth`: 21 passed.
- `mix test --stale`: 6, 9 and 2100 passed (13 excluded), no failure.
- format, compile with warnings as errors, credo --strict, verify_boundaries, ddd.check_migrations: pass.
- Not run, pending on CI: the same as above.

#### More risks

- The check of a connection reads the tokens of its client, which are never cleaned up (one row per refresh):
  a client used for long has many rows behind the one index.

- Review: no blockers. Round 1 closed the OAuth webhooks that outlived their tokens; the same reviewer checked it, with mutations and probes, and found none. Two sentences of ADR-124 were made exact afterwards.
- Left from the review: a small window between taking a subscription over and writing its new key may end it as if the refresh had come late; `webhook_keys_test.exs` is close to the limit of PIN requests per hour, so the next OAuth tests there must clear `accounts.oauth_pins`.
- Closed on the local branch `feat/sprint-122-to-126`, with no pull request yet: the S3 tests and the complete suites are pending on CI.
- End: 2026-12-26T01:19:16+01:00

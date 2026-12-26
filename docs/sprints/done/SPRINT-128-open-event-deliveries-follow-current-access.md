---
id: SPRINT-128
title: "Fix: open MCP event streams and webhooks follow the access and the key as they are now"
slug: open-event-deliveries-follow-current-access
status: done
priority: 90
created_at: 2026-12-26
depends_on: [SPRINT-124]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [bug, mcp, events, webhooks, security]
---

# SPRINT-128 — Fix: open MCP event streams and webhooks follow the access and the key as they are now

## Objetivo

A stream or webhook that is already open stops giving events a few seconds after the member loses access to them, and a stream ends when its key or OAuth connection is revoked, expires or loses the permission.

## Contexto

Two leaks confirmed while running SPRINT-123 and SPRINT-124; their execution logs in `docs/sprints/done/` hold the evidence. What leaks is `type`, `area`, ids and a summary, never the content. Paths are under `tejente/`. Code read on `feat/sprint-122-to-126` at d92372a; nothing was run when planning.

- **Access.** Except for `knowledge.workflow`, `TejenteWeb.Mcp.Events` checks and reads with `session.assigns.deps`, which keeps the areas and roles of when the delivery was built. Reproduced with `knowledge.change`, `knowledge.work` and `knowledge.custody` by restricting the `defaultVisibility` of the area with a stream and a webhook open; a fresh poll is refused with -32024.
- **The other events share that code** (read, not reproduced): `knowledge.expiry`, `knowledge.dispute` and `knowledge.suspicion` go the way of `knowledge.change`. `knowledge.handoff` compares the addressee with `actor.roles` (`ListEvents.shown/6`, `Handoff.participant?/2`), so who loses a role goes on receiving what is handed to it. This corrects the note of SPRINT-124 that it is not affected.
- **Removed member** (read, not reproduced): an open stream still finds them in the old configuration. With the current one, a subscription without arguments (`custody`, `work`, `handoff`) passes `visible?/2` without asking for the member, and the read would then fail at every tick instead of ending.
- **Key.** A stream keeps the actor of its request. Reproduced with an API key revoked, expired and left without the permission. Not tried with OAuth.
- **Silent database.** The library turns an exception in `authorize/3` into a refusal, so today a failed load ends a stream of `knowledge.workflow`.
- To reuse: `Events.deps/2` for `:workflow`, `Listen.standing_key/3`, `WebhookStore.key_of/1`, and the `:unknown` / `:held` marks of `still_visible?/4`. Tests to follow: `mcp/webhook_keys_test.exs`, `mcp/workflow_events_test.exs` ("losing the area ends a live webhook"), `mcp/webhooks_two_servers_test.exs`.
- Decisions to respect: ADR-112, ADR-124, MC29, MC34, MC36, MC37.

## Alcance

### Dentro

- The eight events check and read with the configuration of the network as it is now, on streams and on webhooks. `Events` keeps no path that reads the deps stored at opening once the delivery is live.
- A cache of that configuration per network, on each server, that lasts 5 s and is shared by its streams and webhooks, `knowledge.workflow` included.
- Before each read a stream asks `Listen.standing_key/3` for its key or connection. One that no longer stands, or without a permission of its event, ends it with one `notifications/events/terminated`, and nothing else is read.
- A stream whose member is no longer in the network, or whose network was deleted, ends too.
- When the database does not answer, a stream gives no event, sends `notifications/events/error`, keeps its cursor and tries again at the next poll. This includes `knowledge.workflow`.
- `docs/SPEC.md` (next free MC ids, and the text of MC37 if it changes), `docs/SPEC_INDEX.md`, a new ADR (next free number), a note in ADR-124 where it says that streams are not ended, and the table of `docs/FILE_UPLOADS.md`.

### Fuera

- Clearing the cache when the configuration changes, or sharing it between servers.
- Using the cache for requests: `connect/2`, tools, polls, and the opening of a stream or webhook.
- Caching the check of the key.
- The rules of who sees what, and what a webhook does when its key ends (MC36).
- `/oauth/revoke`, the `subscribe` tool and the e-mails of a workflow.
- Taking back events already sent, or posts already read and being retried.

## Plan de implementación

1. Tests first, seen red: lost access on a stream and a webhook for each event, a lost role with `knowledge.handoff`, a removed member with an open stream, and a stream for each end of a key, with OAuth too. If `knowledge.handoff` or the removed member do not fail, write it in the log and keep the test.
2. The cache: a module of its own in `tejente_web` with an ETS table owned by a supervised process, and its lifetime in the configuration (5 s; shorter in tests, as `events_poll_ms`).
3. `Events`: one function gives the current deps to `authorize/3` and to the read, for every kind. A request uses the deps `connect/2` has just built, also for `knowledge.workflow`, which today loads them again.
4. The key of a stream, and the marks so that a stream waits like a webhook when the database is silent.
5. Docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-26: a stream waits when the database does not answer; it does not end.
- Ricardo, 2026-12-26: the configuration is cached for 5 s per network, instead of loaded on each read (12 queries, about 2.5 ms per load, measured in SPRINT-124).
- Ricardo, 2026-12-26: all the events are covered, `knowledge.handoff` included.
- Settled when planning, on the delay: lost access is cut within the cache plus one poll, about 10 s; an ended key within one poll, about 5 s, as its check is not cached.
- Settled when planning, on the cache:
  - The age counts from before the load starts, with monotonic time.
  - A failed load is not stored, and an entry past its age is never used, not even when the database is silent.
  - The process that needs the configuration loads it, not the owner of the table, so a slow network does not hold the others. Two loads at the same time are accepted.
  - It keeps only what `Composition.load_config/1` answers, never deps, which depend on the member and the key. Entries nobody uses are removed.
- Settled when planning, on a member who is gone: a stream does what a new poll would get, so it ends when the member was removed and goes on in a suspended network, which can still be read. A webhook does what its rebuild does today (`docs/FILE_UPLOADS.md`): with the member removed or the network suspended it reads nothing, keeps its row and cursor, and resumes if they come back. Losing the area ends both.
- Settled when planning, on OAuth: a stream follows the rules of MC36. It outlives its access token while the client has a live token, and with OAuth off for the network (`:held`) it is read nothing and stays open.
- Settled when planning: a session without a key id goes on without the check of the key, as today.
- Settled when planning: only a clear answer ends a delivery. A network that is not found is one; an exception, a timeout or a configuration that is not valid is not.
- `auto_merge: false`: it touches security, as SPRINT-123 and SPRINT-124.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] For each of the eight events, a member who loses what let them see it gets no event written after the cut-off time, on a stream and on a webhook open since before — tests by event. For the seven that take an area, restricting it ends both with one `terminated`.
- [x] Who loses a role gets no `knowledge.handoff` sent to that role, and still gets those sent to them by name — test, on a stream and on a webhook.
- [x] A member removed from the network: their stream ends, also for an event without arguments; their webhook posts nothing, keeps its row, and resumes when they are back — tests.
- [x] A network suspended: a webhook posts nothing and keeps its row; a stream stays open — test.
- [x] A member who gains access is given the new events by a webhook or stream without arguments that was already open — test.
- [x] A stream whose API key is revoked, expires or loses the permission gets one `terminated` and no event written after that — one test each.
- [x] The same with an OAuth connection that is revoked and with one whose tokens have all expired; one with a live token goes on — tests.
- [x] With OAuth off for the network a stream gets no event and is not ended, and goes on when it is on again — test.
- [x] Revoking another key of the same person changes nothing — test.
- [x] The database does not answer, on the check of the key and on the load of the configuration: the stream gets `notifications/events/error` and no event or `terminated`, and the missed event arrives once it answers — tests, one of them with `knowledge.workflow`.
- [x] Several streams and webhooks of one network load its configuration once per lifetime of the cache on a server — test that counts the loads.
- [x] An entry past its age is not used when the load fails, and a failed load is not stored — tests of the cache.
- [x] A poll and the opening of a stream or webhook do not use the cache: right after the area is restricted they are refused, with an entry of before still alive — test.
- [x] `webhook_keys_test.exs`, `webhooks_two_servers_test.exs`, `workflow_events_test.exs` and `events_test.exs` pass with no assertion loosened — review of the diff.
- [x] `SPEC`, `SPEC_INDEX`, the ADR and `FILE_UPLOADS` say what a stream and a webhook do in each case, and the delay — review of the diff.

## Verificación

```bash
cd tejente
mix test apps/tejente_web/test/tejente_web/mcp
mix test --stale
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

Without a database at port 5436, stop and say so: never start Docker or OrbStack. What cannot run on the machine (S3 tests, full suites) is left to CI and written in the log.

## Riesgos y límites

- Ending a good stream or webhook by mistake is worse than ending a bad one a few seconds late: only a clear answer ends it.
- The cache must never serve a request: it would let someone open a subscription with access already lost.
- A stream runs `authorize/3` in its request first and in a process of its own afterwards. If the code cannot tell which one it is, it checks as if the stream were open.
- Tests change the configuration and expect the effect at once: a long cache in the test environment would make them fail or, worse, pass for the wrong reason.
- `webhook_keys_test.exs` is close to the limit of PIN requests per hour: new OAuth tests must clear `accounts.oauth_pins`.
- No key, token or secret in the cache, the logs or crash reports.
- During a rolling update, the streams and webhooks of an old server behave as before.
- Migrations, schema or public API changes: no migration. Streams may now end or send an error notice where they did not. To go back, revert.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers:
- Start: 2026-12-26T12:11:07+01:00
- Branch: feat/sprint-127-to-129 (local, shared by the chain SPRINT-128, 127, 129); worktree tejente-SPRINT-127-129

### What was done

- `TejenteWeb.Mcp.ConfigCache`: an ETS table per server, 5 s (`:events_config_ms`, 100 ms in tests), supervised.
- `TejenteWeb.Mcp.Events`: a stream and a webhook check and read with the configuration as it is now, for the eight
  events; a stream asks `Listen.standing_key/3` before each read and waits, as a webhook, when the database fails. A
  request keeps the deps of `connect/2`, also for `knowledge.workflow`.
- `WebhookStore` no longer builds deps into the session of a delivery.
- SPEC MC38 and MC39, a mention in MC37, SPEC_INDEX, ADR-126, a note in ADR-124, `FILE_UPLOADS.md`.
- Commits: fd3ea6d, 90d4a38, a1d9198, a64c481, 5774c12. No migration, no text of the screens changed.

### Decisions of the execution, for review

- **A request is told from a later read** by the process: a request is answered in the process of its session
  (`session.pid == self()`), a stream reads from a process of its own, a webhook delivery carries a lease. This
  relies on how `phantom_mcp` runs them; a test with a long-lived old entry fails if it stops being true.
- **An ending is confirmed with a fresh load** (not in the plan). With an entry from before a grant, what was opened
  right after the grant was ended at its first read (and the webhook row removed). Reproduced with a test, red
  before the fix. Now only a configuration loaded at that moment ends a delivery.
- A webhook whose network is not found waits, as with a removed member (the deletion removes its row).
- The sprint ids: MC38, MC39, ADR-126.

### Criteria and evidence

Tests in `mcp/open_deliveries_test.exs` (OD) and `mcp/config_cache_test.exs` (CC), all green in the last run.

| Criterion | Evidence | Red with the code of before |
|---|---|---|
| Eight events, lost access, stream and webhook | OD `MC38 <event>: who loses the area ...` (7) and the role test (handoff) | change, expiry, dispute, suspicion, custody, work, handoff: yes. `knowledge.workflow`: no, SPRINT-124 had covered it |
| Lost role, `knowledge.handoff` | OD `who loses a role ...` | yes |
| Removed member | OD `a removed member: ...` (3 streams, 1 webhook) | yes, all four |
| Suspended network | OD `a suspended network ...` | yes |
| Gained access | OD `who gains access ...`, `an old entry never ends ...` | first: yes; second: red before a64c481 |
| Key revoked, expired, permission | OD `a stream whose API key is ...` (3) | yes |
| OAuth revoked, tokens expired, live token | OD `OAuth connections` (2) | yes |
| OAuth off | OD `with OAuth off ...` | yes |
| Another key | OD `revoking another key ...` | no: a guard |
| Database silent | OD `a database that fails on ...` (2) and the `knowledge.workflow` one | yes, all three |
| One load per lifetime | OD `share one load ...` | the module did not exist; fails with the cache bypassed |
| Old or failed entry | CC (5 tests) | the module did not exist |
| Requests do not use the cache | OD `a poll and the opening ... do not use the cache` | a guard; fails with requests treated as open |
| No assertion loosened | `git diff 92cbe6d -- 'tejente/apps/*/test'` shows only new test files | - |
| Docs | SPEC, SPEC_INDEX, ADR-126, FILE_UPLOADS | - |

Red run of OD before any change to `lib`: 2 of 27 passed (the two passing: `knowledge.workflow` and the other key).
Mutations, each caught: no cache (2 tests fail), requests treated as open (1), a webhook posting in a suspended
network (1).

Checks, 2026-12-26, `TEJENTE_TEST_S3=off`, Postgres on 5436, from `tejente/`, at a64c481 (5774c12 only renumbers
the ADR; format, compile, CC and `member_tool_test` were run again after it):

- `mix format --check-formatted`, `mix compile --force --warnings-as-errors`, `mix credo --strict` (no issues),
  `scripts/verify_boundaries.sh`, `MIX_ENV=test mix ddd.check_migrations` (no issues): pass.
- OD + CC with seeds 1 to 5: 33 passed each time.
- `mix test apps/tejente_web/test/tejente_web/mcp`: 1026 passed, 13 excluded.
- `mix test --stale`: no failure (shared 23, contracts 1+1, event_bus 36, accounts 248, knowledge 2596 with 126
  excluded, networks 285, web 2332 with 13 excluded).
- Not run, pending on CI: `scripts/verify.sh` in full (no S3 server here), the full `mix test`, `outbox_e2e` and
  the S3 tests. `gettext.check` not needed: no text of the screens changed.

### Risks and found

- **A removed member cannot come back under the same name** (MB3 reserves it), so "resumes when they are back"
  cannot happen from the screens: that webhook waits until it expires or is unsubscribed. The test restores the
  membership by deleting the reservation.
- Within 5 s of a grant, a delivery that was not refused may skip an event of the newly visible area: its cursor
  moves past it. Inherent to the cache.
- Each read of a stream now costs the check of its key.
- A stream whose client vanished without closing is still found only when something is written to it (as before).

### Review

Independent review of 92cbe6d..e6ceaf4: no blockers, no fix round. Documentation corrected after it (a removed
member does not come back from the screens; an event within 5 s of a grant may be skipped). Left open, all minor:

- With OAuth off, the stream of a removed member is held, not ended, until OAuth is on again; it gets nothing.
- The confirming load costs one full load for each delivery that ends (11 queries of members for 6 streams at once).
- No test shows that a failed load leaves a webhook with its row, nor lost access on a `claim` argument; the
  reviewer proved the webhook case with probes that are not in the suite.
- End: 2026-12-26T13:25:32+01:00

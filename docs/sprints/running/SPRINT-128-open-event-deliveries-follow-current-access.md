---
id: SPRINT-128
title: "Fix: open MCP event streams and webhooks follow the access and the key as they are now"
slug: open-event-deliveries-follow-current-access
status: running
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

- [ ] For each of the eight events, a member who loses what let them see it gets no event written after the cut-off time, on a stream and on a webhook open since before — tests by event. For the seven that take an area, restricting it ends both with one `terminated`.
- [ ] Who loses a role gets no `knowledge.handoff` sent to that role, and still gets those sent to them by name — test, on a stream and on a webhook.
- [ ] A member removed from the network: their stream ends, also for an event without arguments; their webhook posts nothing, keeps its row, and resumes when they are back — tests.
- [ ] A network suspended: a webhook posts nothing and keeps its row; a stream stays open — test.
- [ ] A member who gains access is given the new events by a webhook or stream without arguments that was already open — test.
- [ ] A stream whose API key is revoked, expires or loses the permission gets one `terminated` and no event written after that — one test each.
- [ ] The same with an OAuth connection that is revoked and with one whose tokens have all expired; one with a live token goes on — tests.
- [ ] With OAuth off for the network a stream gets no event and is not ended, and goes on when it is on again — test.
- [ ] Revoking another key of the same person changes nothing — test.
- [ ] The database does not answer, on the check of the key and on the load of the configuration: the stream gets `notifications/events/error` and no event or `terminated`, and the missed event arrives once it answers — tests, one of them with `knowledge.workflow`.
- [ ] Several streams and webhooks of one network load its configuration once per lifetime of the cache on a server — test that counts the loads.
- [ ] An entry past its age is not used when the load fails, and a failed load is not stored — tests of the cache.
- [ ] A poll and the opening of a stream or webhook do not use the cache: right after the area is restricted they are refused, with an entry of before still alive — test.
- [ ] `webhook_keys_test.exs`, `webhooks_two_servers_test.exs`, `workflow_events_test.exs` and `events_test.exs` pass with no assertion loosened — review of the diff.
- [ ] `SPEC`, `SPEC_INDEX`, the ADR and `FILE_UPLOADS` say what a stream and a webhook do in each case, and the delay — review of the diff.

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
- Branch: sprint/sprint-128-open-event-deliveries-follow-current-access

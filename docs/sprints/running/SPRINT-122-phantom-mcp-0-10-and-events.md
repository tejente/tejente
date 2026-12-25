---
id: SPRINT-122
title: phantom_mcp 0.10.0-rc.1 from Hex, and MCP Events that follow the published extension
slug: phantom-mcp-0-10-and-events
status: running
priority: 90
created_at: 2026-12-25
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [mcp, events, webhooks, dependencies]
---

# SPRINT-122 — phantom_mcp 0.10.0-rc.1 from Hex, and MCP Events that follow the published extension

## Objetivo

Tejente serves its MCP with `phantom_mcp` 0.10.0-rc.1 from Hex instead of a git commit, and its events say when they happened and whether more are waiting, so a client of the MCP Events extension works with them.

## Contexto

Asked for by Ricardo on 2026-12-25, urgent. Case `case_509ce808-456f-49c7-90c0-4949c9df7bc6`, planning work `work_4815f2a7-3ca5-4a01-806e-36ea0398dd69`. Code read at `dev` 5d850ef. Paths are under `tejente/`. The work calls the web app `knowledge_network_web`; it is `apps/tejente_web`.

What was read when planning (nothing was compiled or run):

- `apps/tejente_web/mix.exs` pins `phantom_mcp` to git ref `1de2b8c`. `v0.10.0-rc.1` is 80 commits ahead. In `lib/phantom/event*` only the optional loading of `Group` changed; `Event.Webhook.Store` did not. `Phantom.Event.Supervisor`, used by `test/support/mcp_helpers.ex`, is still there. `group` 0.3.2 is already in `mix.lock`; Elixir 1.19 or later is required and we run 1.20.
- **`GET` changes.** `Phantom.Plug` answered a `GET` with 405 when it had no `pubsub`. Now it always opens an SSE stream. AUTH8 says `GET /mcp` is 405, and `transport_test.exs` (MC3) checks it.
- Also new: a legacy batch from `2025-06-18` or `2025-11-25` gets 400; `events` announces `listChanged: true`; `subscriptions/listen` works without `pubsub`; a notification with an `id` gets "method not found".
- **Our events carry the wrong time.** `TejenteWeb.Mcp.Events.occurrence/1` does not pass the `at` that `ListEvents` returns, so the library writes the time of the read. The extension defines `timestamp` as when the event occurred, and clients order webhooks by it. For the same reason `maxAgeMs` never leaves an old event out.
- **`hasMore` is always false** unless the client sends `maxEvents`. `ListEvents` returns at most 50 events and reads at most 500 rows, and does not say that it stopped there. Nothing is lost, but a client with a backlog waits a whole poll between pages.
- Extension: [SEP-3415](https://modelcontextprotocol.io/seps/3415-events-extension) (Final) and [ext-events](https://github.com/modelcontextprotocol/ext-events) (Beta), with JSON schemas since 2026-12-11.
- Decisions to respect: ADR-112 (one server delivers each webhook; it names what to check when the library is updated), ADR-049 (which part of the input the library validates), ADR-024.

## Alcance

### Dentro

- `phantom_mcp` at exactly `0.10.0-rc.1` from Hex in `apps/tejente_web/mix.exs` and `mix.lock`, without the comment about git. No other dependency moves unless the new version needs it.
- `git` and its comment leave the build stage of `Dockerfile`, as no git dependency is left.
- `GET` to the MCP address stays 405, for every protocol version, after the same authentication as today.
- `timestamp` of every event, by poll, stream and webhook, is the time of the event.
- `hasMore` is true when there may be more to read after the cursor given.
- A comparison of `events/list`, `poll`, `stream`, `subscribe` and `unsubscribe` with the extension, as a short table in the pull request: what complies, what does not and whose it is (ours or the library's). A gap of ours that is small and changes no domain rule is fixed here; any other is listed and left.
- One run with a real client, `@tanstack/ai-mcp`, against the development server.
- `docs/SPEC.md` (next free MC ids), `docs/SPEC_INDEX.md`, the mentions of ref `1de2b8c` in ADR-112 and a new ADR (the next free number): the version, why a release candidate, and the `GET`.

### Fuera

- Webhooks of a revoked key: SPRINT-123.
- Workflow events and subscriptions by mail (`work_72de6058-8905-430d-941c-eda3eb4d6574`).
- The runtime and development tools of the library (`mount_runtime_tools`, `mount_dev_tools`): they are not mounted.
- New event types, or more data in the payload.
- A test with ChatGPT or another hosted client, which needs a public installation.
- A fork of the library. A defect of the library is reported in the pull request.

## Plan de implementación

1. Move the dependency, compile and run the MCP tests without touching anything else. Write down what breaks.
2. `GET`: tighten the MC3 test to exactly 405, also with a legacy protocol version; then answer it in `TejenteWeb.McpPlug`.
3. `timestamp`: tests by poll, stream and webhook with an event written before the read, seen red; then pass `at`. A test that `maxAgeMs` leaves an old event out and answers `truncated: true`.
4. `hasMore`: `ListEvents` says whether it stopped at its limit or at its scan; tests in `list_events_test.exs` and by MCP. A delivery that does not hold its row still reads nothing and keeps its cursor.
5. `Dockerfile`.
6. Compare with the extension and fix what the scope allows.
7. The run with the real client, then the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-25 (work): version 0.10.0-rc.1 from Hex, no fork, no change of domain behaviour; push, merge and deployment need his permission, hence `auto_merge: false`.
- Ricardo, 2026-12-25: the real client is TanStack on the local machine. It covers webhooks only; poll and stream rest on our tests.
- Ricardo, 2026-12-25: the webhooks of a revoked key go in their own sprint.
- Settled when planning: the exact version is pinned, as a release candidate may break its API.
- Settled when planning: `GET` stays 405. Opening it would hold a connection per client for a stream on which we send nothing.
- Settled when planning: `listChanged: true` and `subscriptions/listen` are left as the library gives them.
- Settled when planning: the script of the real client is not committed and adds no dependency to the repository; it lives in a temporary folder, and its commands and output go in the execution log.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `mix.lock` has `phantom_mcp` 0.10.0-rc.1 from Hex and no `:git` entry — `grep -c '{:git' mix.lock` prints 0.
- [ ] `GET` to `/n/:network/mcp` with a valid key answers 405, with and without `mcp-protocol-version: 2025-06-18` — test in `transport_test.exs`.
- [ ] An event read after it happened carries its own time by poll, stream and webhook — tests in `events_test.exs`.
- [ ] `events/poll` with `maxAgeMs` leaves out an older event and answers `truncated: true` — test.
- [ ] With more than 50 events waiting, the first poll answers `hasMore: true`, and following the cursor gives every event once and ends in `hasMore: false` — test.
- [ ] `webhooks_two_servers_test.exs`, `events_test.exs`, `handoff_test.exs`, `custody_test.exs` and `work_tools_test.exs` pass, and no existing assertion is loosened — review of the diff.
- [ ] The release image builds without `git` — the image job of CI.
- [ ] `@tanstack/ai-mcp` lists the events, subscribes with a local callback, gets a signed event that its own check accepts, refreshes and unsubscribes, after which a new event does not arrive — commands, versions and output in the execution log.
- [ ] The table of the comparison is in the pull request.

## Verificación

```bash
cd tejente
mix deps.get
mix test apps/tejente_web/test/tejente_web/mcp apps/tejente_knowledge/test/tejente/knowledge/list_events_test.exs
scripts/verify.sh
```

By hand, with the development server on localhost and a test network created for it (never Laura's):

- The run of the real client described above. Development allows local callbacks (`allow_private_webhook_urls` in `config/dev.exs`).
- Expected: one POST per event, `timestamp` equal to the time of the change, and none after unsubscribing.

## Riesgos y límites

- It is a release candidate and the extension is in Beta: both may change. To go back, revert the pull request; there is no migration.
- ADR-112 depends on how the library derives the id of a subscription and names its delivery processes. If a test of two servers fails for that, stop and block the sprint: do not change the lease.
- If the TanStack client fails for a defect of its own, say so with the output; do not bend the server to it.
- The key used in the run is a test key and never goes in the log, nor does the signing secret.
- Migrations, schema or public API changes: no migration. `timestamp` and `hasMore` change value, not shape.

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
- Start: 2026-12-25T22:35:34+01:00
- Branch: sprint/sprint-122-phantom-mcp-0-10-and-events

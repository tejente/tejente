---
id: SPRINT-122
title: phantom_mcp 0.10.0-rc.1 from Hex, and MCP Events that follow the published extension
slug: phantom-mcp-0-10-and-events
status: done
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

- [x] `mix.lock` has `phantom_mcp` 0.10.0-rc.1 from Hex and no `:git` entry — `grep -c '{:git' mix.lock` prints 0. Evidence: `grep -c '{:git' mix.lock` prints 0; the entry is `{:hex, :phantom_mcp, "0.10.0-rc.1", ...}`.
- [x] `GET` to `/n/:network/mcp` with a valid key answers 405, with and without `mcp-protocol-version: 2025-06-18` — test in `transport_test.exs`. Evidence: `transport_test.exs` MC3 (exactly 405) and MC32, seen red as a timeout first.
- [x] An event read after it happened carries its own time by poll, stream and webhook — tests in `events_test.exs`. Evidence: `events_test.exs` MC33 (poll, stream, webhook), seen red with the time of the read.
- [x] `events/poll` with `maxAgeMs` leaves out an older event and answers `truncated: true` — test. Evidence: `events_test.exs` MC33 `maxAgeMs`, seen red.
- [x] With more than 50 events waiting, the first poll answers `hasMore: true`, and following the cursor gives every event once and ends in `hasMore: false` — test. Evidence: `events_test.exs` MC34 (55 events) and `list_events_test.exs` MC34, seen red.
- [x] `webhooks_two_servers_test.exs`, `events_test.exs`, `handoff_test.exs`, `custody_test.exs` and `work_tools_test.exs` pass, and no existing assertion is loosened — review of the diff. Evidence: in the run of the MCP tests below (S3 tests excluded); the only existing assertion changed is MC3, from `in [405, 400]` to `== 405`.
- [ ] The release image builds without `git` — the image job of CI. Pending on CI: `git` is out of `Dockerfile`, no image was built.
- [x] `@tanstack/ai-mcp` lists the events, subscribes with a local callback, gets a signed event that its own check accepts, refreshes and unsubscribes, after which a new event does not arrive — commands, versions and output in the execution log. Evidence: "Real client run" below.
- [x] The table of the comparison is in the pull request. Evidence: "Comparison with the Events extension" below; there is no pull request, so it is in this log.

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

- Start: 2026-12-25T22:35:34+01:00
- Branch: feat/sprint-122-to-126 (local, shared by the chain SPRINT-122 to SPRINT-126)
- Worktree: tejente-SPRINT-122-126
- Executor agent: sprint-executor
- PR: none (local chain: nothing pushed; what the sprint asks to put in the pull request is below)
- CI: pending, nothing was pushed
- Review: pending
- Merge (commit):
- End:
- Notes / blockers:

### What the new version broke (step 1)

With only the dependency moved: `GET` opened an SSE stream and never ended, so `transport_test.exs` MC3 hung and the
tests after it in that module timed out on the same HTTP connection. Nothing else in the MCP tests failed for the
version; the other failures of that run were the S3 modules, as no S3 server exists here. Only `phantom_mcp` moved in
`mix.lock`. The `deliveryStatus`, lease and subscription id of ADR-112 hold: `webhooks_two_servers_test.exs` passes.

### Comparison with the Events extension

Against SEP-3415 and `ext-events` (`specification/beta/events/events.mdx`, `schema/beta/schema.ts`), read on
2026-12-25. "Complies" is from reading our code and the library's, plus the tests and the client run named below; no
conformance suite was run.

| Method | Complies | Does not, and whose it is |
|---|---|---|
| `events/list` | Name, description, delivery modes, `inputSchema`, `payloadSchema`, pagination | Ours, fixed: `knowledge.handoff` declared `claim` and `area` and rejects both (MC35). Ours, listed: `knowledge.custody` and `knowledge.work` declare `claim` and reject it alone; removing it would reject `area` plus `claim`, accepted today. "Exactly one of `claim` or `area`" is not in the schema |
| `events/poll` | Fields, `Mcp-Name` check, error codes, `maxEvents`, `maxAgeMs`, `truncated`, `nextPollMs` | Ours, fixed: `timestamp` was the time of the read (MC33) and `hasMore` was always false (MC34). Ours, listed: a cursor that is not a number is `InvalidParams`, not a fresh cursor with `truncated` (MC7 asserts it) |
| `events/stream` | `active` first, subscription id in `_meta`, heartbeat with cursor, `terminated` on lost access, event times (MC33) | Nothing found |
| `events/subscribe` | Authenticated principal, `https` only (except where private callbacks are allowed), `whsec_` secret, verification before delivery and rate limit per host, SSRF check at delivery, TTL grant and `refreshBefore`, refresh keeps the cursor, `deliveryStatus`, Standard Webhooks headers, retries, `410`/`413` final | Library: `maxAgeMs` with a cursor answers `truncated: true` but still posts the older events when newer ones exist (seen with a throwaway test). Library: `delivery.mode` is not checked. Ours, listed: a revoked key keeps receiving (SPRINT-123); no limit of subscriptions per principal (`ResourceExhausted` is never answered); the grace of an old secret does not survive a move between servers (ADR-112) |
| `events/unsubscribe` | Resolved by principal, URL, name and arguments, empty result, any server (MC27) | Library: an unknown subscription answers an empty result, not `NotFound` (seen with a throwaway test) |

### Real client run

`@tanstack/ai-mcp` 1.5.2 (with `@modelcontextprotocol/client` 2.6.0), Node 22.23.1, installed with
`pnpm add --ignore-scripts` in a temporary folder outside the repository (the machine turns `npm` into `pnpm`).
Development server: `PORT=4022 mix phx.server`, database `tejente_dev` on port 5436, a network and a member key made
for the run by a throwaway `mix run` script. Client: `node run.mjs`, which subscribes with
`createMCPClient({experimental_events: {store}})`, receives with `createMCPEventWebhook` on `127.0.0.1:4023` and makes
the changes with `tools/call propose`. A 204 is the receiver of the library having verified the signature and accepted
the event. No key nor secret was printed; the key file was deleted and the server stopped afterwards. Output:

```text
events/list: knowledge.change [poll,push,webhook], knowledge.custody [poll,push,webhook], knowledge.dispute [poll,push,webhook], knowledge.expiry [poll,push,webhook], knowledge.handoff [poll,push,webhook], knowledge.suspicion [poll,push,webhook], knowledge.work [poll,push,webhook]
POST received: verification -> receiver answered 200
events/subscribe: {"id":"sub_8fdfa4a1da186864","refreshBefore":"2026-12-25T22:11:09.962Z","cursor":"1","truncated":false}
change made: HTTP 200, claim_3fc33f90-f058-4ee9-85ec-b00664d0b243, between 2026-12-25T22:01:09.982Z and 2026-12-25T22:01:10.078Z
POST received: event -> receiver answered 204
event accepted: {"eventId":"event_81d742c4-d4c9-4021-88a8-68c74230302d","name":"knowledge.change","timestamp":"2026-12-25T22:01:10.068Z","data":{"type":"ClaimPublished","claim":"claim_3fc33f90-f058-4ee9-85ec-b00664d0b243","summary":"ClaimPublished in projects","area":"projects"},"cursor":"1"}
  same claim: true; timestamp within the change: true
events/subscribe (refresh): {"id":"sub_8fdfa4a1da186864","refreshBefore":"2026-12-25T22:11:15.111Z","cursor":"2","truncated":false,"deliveryStatus":{"active":true,"lastDeliveryAt":"2026-12-25T22:01:14.995326Z","lastError":null}}
change made: HTTP 200, claim_f1453599-1608-4416-92dd-ff49e2ada778, between 2026-12-25T22:01:15.114Z and 2026-12-25T22:01:15.189Z
POST received: event -> receiver answered 204
event accepted: {"eventId":"event_013f2fce-0f5f-44e9-8852-2063d9da0b55","name":"knowledge.change","timestamp":"2026-12-25T22:01:15.183Z","data":{"type":"ClaimPublished","claim":"claim_f1453599-1608-4416-92dd-ff49e2ada778","summary":"ClaimPublished in projects","area":"projects"},"cursor":"2"}
  same claim: true; timestamp within the change: true
events/unsubscribe: done
change made: HTTP 200, claim_6380f77e-55f8-4023-91df-48865c64c8fe, between 2026-12-25T22:01:20.114Z and 2026-12-25T22:01:20.179Z
POSTs in the 12 s after the third change: 0
events accepted in all: 2; distinct eventId: 2; POSTs in all: 3
```

### Checks

Local, with `TEJENTE_TEST_S3=off` (no S3 server here, so `scripts/verify.sh` was not run whole): see below.

| Command (from `tejente/`) | Result |
|---|---|
| `mix format --check-formatted` (root and every app) | exit 0 |
| `MIX_ENV=test mix compile --force --warnings-as-errors` | exit 0 |
| `mix credo --strict` | found no issues |
| `scripts/verify_boundaries.sh` | exit 0 |
| `MIX_ENV=test mix ddd.check_migrations` | no issues |
| `mix test apps/tejente_web/test/tejente_web/mcp apps/tejente_knowledge/test/tejente/knowledge/list_events_test.exs` | 928 passed, 13 excluded; 8 passed |
| `mix test --stale` (all apps) | 0 failed: 23, 1, 1, 36, 249, 1, 2493, 285 and 2234 passed |

No texts changed, so `gettext.check` was not run. No migration, so no rollback was run.

Review fix round 1 (webhook pacing, the empty scan on a delivery without its row, a forbidden host on `GET`). Red
first: the second page of a backlog of 55 arrived 21 ms after the first; the delivery without its row moved its cursor
past the empty scan; the host case answered 405 with the host check disabled. After the fix: the MCP `events`,
`transport`, `webhooks_two_servers`, `handoff` and `member_tool` files 81 passed, `list_events` 8 passed; format,
compile with warnings as errors and credo clean; `mix test --stale` 0 failed (23, 1, 1, 36, 248, 1, 2493, 285 and
2214 passed).

Pending on CI: the release image builds without `git`, and the S3 tests.

### Found and not changed

- The Phoenix parameter filter does not cover `delivery.secret`, so a log at `debug` level (development) has the
  signing secret of each `events/subscribe`; production logs at `info`. It predates this sprint.
- The library reads the next page at once when told `hasMore`, without waiting for the posts under way nor bounding
  them: the review measured 300 posts at the same time for 300 waiting events. A webhook delivery is therefore never
  told (review fix round 1) and reads one page at each read interval, as before; poll and stream get the real value.
  The posts of one page are still concurrent, as they were.
- Review: one blocker (webhook backlog posted all at once), fixed in round 1 (`da5ee58`) and checked by the orchestrator: the MC34 tests passed 5 runs in a row.
- Closed on the local branch `feat/sprint-122-to-126`, with no pull request yet: the image without git, the S3 tests and the complete suites are pending on CI.
- End: 2026-12-25T23:41:44+01:00

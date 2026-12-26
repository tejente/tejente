---
id: SPRINT-125
title: A person follows a workflow by e-mail
slug: workflow-subscribe-by-email
status: done
priority: 87
created_at: 2026-12-25
depends_on: [SPRINT-124]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [workflows, mail, mcp]
---

# SPRINT-125 — A person follows a workflow by e-mail

## Objetivo

A person tells their agent which changes of a workflow they want to know, and gets them by e-mail while they can see its area.

## Contexto

Asked for by Ricardo on 2026-12-23 and 2026-12-25. Second of three sprints: here the mail has a default text; SPRINT-126 adds own titles, templates, the final summary and leaving from the mail. Case `case_c83233b6-b514-40d3-a3bf-329f3fedb31b`, planning work `work_c1cecfb0-8baa-46b9-a511-0392871ee9ec`, custody document `document_176ca099-d82e-4b9b-9c96-56b5b7797d92` (its text is summed up here; no need to open it). Code read at `dev` e82873c; nothing was compiled or run. Paths are under `tejente/`.

- `subscribe` (ADR-012) follows a claim, an area or a query, and its notices go to a webhook or the log, one digest per person. It is another mechanism and stays as it is.
- **Do not send through the notice outbox.** `DeliverNotices` marks a whole digest or none of it, so a mail that fails would repeat the webhook, and the webhook of the instance would receive every workflow notice.
- `TejenteWeb.DocumentNotifier` is the model of a mail to members: it looks up addresses, checks access again and uses `Mail.enabled_for?/1`, `Mail.deliver_for/2` (the mail of the network first, ADR-118) and `Mail.recipient_locale/1`.
- The scheduler runs each process for all networks every `TEJENTE_JOBS_INTERVAL` seconds, one node at a time, with 120 s per network.
- The events carry little: not the name of the case, nor the previous phase, nor the reason of a cancel. When the mail is sent the case may have moved on, so what the mail says is fixed when the event is written.
- `WorkCreated`, `WorkAssigned`, `WorkStateChanged`, `WorkClosed` and `WorkOverdue` are on the stream of the work; its case and phase are in the work.
- `MemberRemovedSubscriber` ends the subscriptions of who leaves (MB3).

## Alcance

### Dentro

- Actions of the `workflow` tool: `subscribe` (`requestId`, `area` or `id`, `events`), `subscriptions` (mine), `subscription` (`id`; with `requestId` and `events`, replaces the whole list) and `unsubscribe` (`requestId`, `id`). They are always for the person of the key: nobody subscribes somebody else.
- `events` is a list of `{event, phases}`. Names: `case.started`, `case.advanced`, `case.finished`, `case.stalled`, `case.blocked`, `case.resumed`, `case.cancelled`, `work.created`, `work.assigned`, `work.state_changed`, `work.closed`, `work.overdue`, `workflow.proposed`, `workflow.approved`, `workflow.rejected`, `workflow.archived`. The `work.*` ones are only of works of a case.
- `phases` is optional and not allowed in `workflow.*`. For `case.advanced` it is the new phase; for `case.started`, the first one; for the rest, the phase it happens in. A name that is not in the approved version is refused naming it. `subscription` marks the ones a later version no longer has.
- One subscription per person and workflow. `subscribe` again adds events and replaces those repeated.
- It has no end date. It ends when the person leaves the network or can no longer see the area, when the network is deleted, and when the workflow is archived and none of its cases is open.
- A queue of its own in `knowledge`, written in the transaction of the event, unique by subscription and event, with the values the mail needs: names of workflow and case, phase, previous phase, title, state and outcome of the work, assignees, who did it, reason and date.
- A scheduler process that sends: checks membership and access again, groups what waits for a person in one mail per network, and marks each mail on its own. A failed one is tried again on the next run and dropped after 48 hours.
- The mail, in the language of the person: what happened, case, phase, who has it, who did it, reason, and a link to the case. It says how to stop it.
- `subscribe` answers whether mail can be sent (the network or the instance has mail, and the person has an address) and says so when it cannot.
- Permissions: `knowledge.workflow.read`, `knowledge.work.read` and `knowledge.claim.subscribe`. No new one.
- `help` of `workflow`: the four actions with an example each, and a table with the 16 events, when each one happens and whether it takes `phases`. It comes from the same list that validates `events`. The description of the tool says that the names are in `help`, and an unknown event is refused with the valid ones.
- `help` says how it differs from the `subscribe` tool (that one follows knowledge, this one follows cases) and from the MCP event `knowledge.workflow` (for agents); the help of `subscribe` points here.
- One line in the core of the network skill (`apps/tejente_knowledge/priv/skills/network_skill_core.md`, with a new core number, not `important`, ADR-084): when the person asks to be told about a workflow, offer `workflow subscribe`.
- An expand migration with row level security; `docs/SPEC.md` (next free WF ids), `docs/SPEC_INDEX.md`, `docs/CONTEXT_MAP.md`, an ADR (the next free number), texts in `en` and `es`, and `no_leak_world.ex`.

### Fuera

- Own titles and templates, the final summary and the link to leave: SPRINT-126.
- Webhooks, chat or any other channel. A web screen to manage subscriptions.
- Changing `subscribe`, `list_subscriptions` or `DeliverNotices`.
- Works that belong to no case.

## Plan de implementación

1. Tests first, seen red, of the use cases and of what each event puts in the queue.
2. Migration, domain and stores (with the contract tests of the in-memory ones).
3. The four use cases and the routing from `Context.emit/6`, which already runs in the transaction of the event.
4. The send use case, its port and the adapter of the web, and the scheduler process (`runtime.exs` and `config.exs` list them).
5. The actions of the tool, `help`, the no-leak test and docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-23: actions of `workflow`, not a new tool; several events at once, with a filter by phase.
- Ricardo, 2026-12-25: the mail carries names, phase, who has it, reason and link; never descriptions of works, nor the content of claims or documents. This is an exception to "a notice never carries event data" (ADR-026), and the ADR says so.
- Ricardo, 2026-12-25: changes made by the person's own user are told too, as their agents act with it.
- Ricardo, 2026-12-25: events with the default text are grouped in one mail per run.
- Settled when planning: no end date, unlike the 90 days of `subscribe`: a mail that stops coming on its own reads as "nothing happened".
- Settled when planning: losing access ends the subscription for good; getting it back does not revive it.
- Settled when planning: `workflow.proposed` and `workflow.rejected` reach only who may see that version (WF5).
- Ricardo, 2026-12-25: the help tells the agent every event there is, and a test keeps it so; the network skill mentions it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With `case.advanced` filtered to `implementacion`, starting a case and moving it to `planificacion` sends nothing; moving it to `implementacion` sends one mail — test. Evidence: `follows_test.exs` WF42 case.advanced filtered to a phase sends one mail, on reaching it.
- [x] Two quick advances before a run give one mail with both, each with its own phase — test. Evidence: `follows_test.exs` WF44 two quick advances before a run give one mail with both.
- [x] A block arrives with its reason, also when the phase has an exit — test. Evidence: `follows_test.exs` WF43 a block arrives with its reason, also when the phase has an exit.
- [x] An event that was not asked for sends nothing — test. Evidence: `follows_test.exs` WF42 an event that was not asked for sends nothing.
- [x] Without access to the area, `subscribe` answers as if the workflow did not exist; losing it between the event and the run sends nothing and ends the subscription — tests. Evidence: `follows_test.exs` WF40 (without access; losing it between the event and the run).
- [x] Leaving the network and deleting it remove subscriptions and queue — tests. Evidence: `follows_test.exs` WF46 leaving the network; `postgres/delete_network_test.exs` with a follow and a queued mail.
- [x] A mail that fails is sent on the next run, without repeating the ones that went out nor touching the notices; after 48 hours it is dropped — tests. Evidence: `follows_test.exs` WF45 (next run, no repeats, notices unchanged; dropped after 48 hours).
- [x] A rolled back transaction leaves nothing in the queue, and the same event twice gives one row — tests. Evidence: `follows_test.exs` WF41 rolled back transaction; `FollowStoreContract` WF41 one row by follow and event (memory and Postgres).
- [x] With no mail configured, `subscribe` works and says that nothing will be sent — test. Evidence: `follows_test.exs` and `mcp/workflow_follow_tools_test.exs` WF47.
- [x] A phase that does not exist, an unknown event and `phases` in a `workflow.*` event are refused naming them — tests. Evidence: `follows_test.exs` and `mcp/workflow_follow_tools_test.exs` WF39.
- [x] Nobody sees, changes or ends the subscription of another person — test. Evidence: `follows_test.exs` WF40 and `mcp/workflow_follow_tools_test.exs` WF39.
- [x] Neither the address nor the text of a mail reaches the log — test. Evidence: `mcp/workflow_follow_tools_test.exs` WF48 (refused post, raising post, sent).
- [x] The migration only adds tables — `MIX_ENV=test mix ddd.check_migrations`. Evidence: `ddd.check_migrations: lint, lock, shape, drift, events - no issues`; on a database of its own the migration applied, rolled back and applied again.
- [x] The no-leak test covers the four actions — `mcp/no_leak_test.exs`. Evidence: `mcp/no_leak_test.exs` with the four actions in `no_leak_world.ex`.
- [x] `help` lists every event the code accepts, with when it happens and whether it takes `phases`; adding one without its text fails — `help_test.exs`. Evidence: `mcp/help_test.exs` WF48; with an event `case.extra` added without text, 9 tests of `help_test.exs` failed (KeyError).
- [x] The help of `subscribe` points to `workflow` — test. Evidence: `mcp/help_test.exs` WF48 the help of subscribe points to workflow.
- [x] The core of the network skill has the line and a new core number, and the house rules of a network stay — tests of the network skill. Evidence: `network_skill_test.exs` WF48 (core 4, not important, house rules kept) and the pinned fixture.

## Verificación

```bash
cd tejente
mix test --stale
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

## Riesgos y límites

- Delivery is at least once: a server that stops between sending and marking may repeat a mail.
- The mail arrives within one interval of the scheduler, not at once.
- No mail is sent inside a transaction. A slow mail server must not use up the 120 s of the network: bound what one run sends and leave the rest for the next.
- Every case event now looks for subscriptions inside its transaction: one indexed read, and nothing else when there are none.
- Whoever runs the mail server of the network reads the reasons that go through it (ADR-118).
- Tests and simulation use networks made by the test, never a real one.
- A new core publishes a new version of the network skill in every network: agents that have it installed will be told there is an update.
- Migrations, schema or public API changes: one expand migration and four actions. To go back, revert; the tables may stay.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-26T02:04:18+01:00
- Branch: feat/sprint-122-to-126 (chain branch, local)
- Worktree: tejente-SPRINT-122-126
- Executor agent: sprint-executor
- PR: none (local chain)
- CI: pending; nothing was pushed
- Review:
- Merge (commit):
- End:
- Notes / blockers:

### Execution (executor)

- Commits: `feat(knowledge): queue workflow changes for who subscribes to them`, `feat(skills): offer workflow subscribe in the core of the network skill`, `feat(mcp): follow a workflow by e-mail with the workflow tool`, `docs: record the workflow subscriptions by e-mail`.
- Checks (from `tejente/`, 2026-12-26, `TEJENTE_TEST_S3=off`, Postgres of the chain on 5436): `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix credo --strict` (no issues), `mix gettext.check`, `scripts/verify_boundaries.sh`, `MIX_ENV=test mix ddd.check_migrations` all passed.
- `mix test --stale`, first run after the code: shared 23, networks_contracts 1, accounts_contracts 1, event_bus 36 (2 excluded), accounts 249, knowledge_contracts 1, knowledge 2545 (126 excluded), networks 285, web 2284 (13 excluded); no failures.
- `mix test --stale` again at the end (after touching `follows/domain/events.ex` for the help mutation): knowledge 2169 passed (126 excluded), web 2125 passed (13 excluded), the other apps no stale tests.
- Not run: `scripts/verify.sh` as a whole (no S3 server here, so the `:s3` tests did not run), `:timing` and `outbox_e2e` tests, CI.
- Red tests seen: the web tests (tools, mail, help, no-leak, network skill) failed before their code. The core tests were written before the code but first run after it; their red evidence is by mutation: no queue (15 failed), no check of the version's visibility (1), no access check when sending (1), no isolation of the queue write (1).
- No mail went to a real server or address: tests use the fake post of the instance mail and the in-memory double.
- For the review: what the mail says is an exception to ADR-026 (ADR-125).

#### Settled while implementing (crux-engine, 2026-12-26)

- **A workflow the person no longer sees while they keep its area** (never approved, and they stop approving): nothing of it is sent, listed or named, and the subscription is not ended; its owner can still `unsubscribe` by id.
  - Evidence: the list of endings in the sprint (leaving the network, losing sight of the area, network deleted, archived with no open case) does not have this one, and the workflow may be approved later.
  - Confidence: medium.
  - It would change if Ricardo wants it ended.

### Fix round 1 (executor, 2026-12-26)

- Blocker (WF5, WF38) fixed: sending also asks `Workflows.seen`, `subscriptions` and `subscription` too.
- Small fixes: the open cases are read before what waits when ending an archived one; the mail of a reopened work shows who has it afterwards; the log of a lost mail names the event type, event id and network id; control characters and line separators become a space in the values of the mail; the in-memory `isolated` undoes its writes; tests for a `work.*` event filtered by phase and for the fresh configuration when sending.
- Cost on the write path: with no subscription in the area, three statements by event (`SAVEPOINT`, read, `RELEASE`), not one. The savepoint cannot be opened only when there are subscriptions, as the read that says so needs it: a failed statement would end the transaction of the case. Text and ADR-125 corrected.
- Red seen before the code: the three WF5 tests, the finishing case, the reopened work, the log ids and the undo of `isolated` (core), and the forged line (web). The `work.*` filter and the fresh configuration covered what already worked, so they were seen red by mutation: work events with no phase (2 failed), `current/1` returning the old scope (the new web test failed). Sending without `Workflows.seen` fails the same web test.
- Checks after the fix: `format`, `compile --warnings-as-errors`, `credo --strict`, `gettext.check`, `verify_boundaries.sh`, `ddd.check_migrations` passed; `mix test --stale`: knowledge 2176 passed (126 excluded), web 2127 passed (13 excluded), the other apps no stale tests.

#### Review

- One blocker (the name and the archive reason of a never approved workflow reached a person who could no longer see it), fixed in round 1 and checked by the same reviewer on Postgres, with mutations: no blockers left.
- Three small suggestions of the second review go into SPRINT-126, which changes the same files: bidirectional overrides in the subject, the order of the two reads of `deliver`, and one visibility check per subscription instead of one per item.
- Closed on the local branch `feat/sprint-122-to-126`, with no pull request yet: the S3 tests and the complete suites are pending on CI.
- End: 2026-12-26T03:04:31+01:00

---
id: SPRINT-124
title: An agent follows a workflow or a case with the MCP event knowledge.workflow
slug: mcp-event-knowledge-workflow
status: done
priority: 88
created_at: 2026-12-25
depends_on: [SPRINT-122, SPRINT-123]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [mcp, events, workflows]
---

# SPRINT-124 — An agent follows a workflow or a case with the MCP event knowledge.workflow

## Objetivo

An agent that follows an area or one case is told, by poll, stream or webhook, when a case starts, changes phase, is blocked or ends, instead of asking again and again.

## Contexto

Asked for by Ricardo on 2026-12-25. First of three sprints. Case `case_c83233b6-b514-40d3-a3bf-329f3fedb31b`, planning work `work_c1cecfb0-8baa-46b9-a511-0392871ee9ec`, custody document `document_176ca099-d82e-4b9b-9c96-56b5b7797d92` (its text is summed up here; no need to open it). Code read at `dev` e82873c; nothing was compiled or run. Paths are under `tejente/`.

- `cases` and `workflows` already write `CaseStarted`, `CaseAdvanced`, `CaseFinished`, `CaseStalled`, `CaseBlocked`, `CaseResumed`, `CaseCancelled`, `CaseAttached`, `WorkflowProposed`, `WorkflowApproved`, `WorkflowRejected` and `WorkflowArchived`, on the streams `case:<id>` and `workflow:<id>`. The case ones carry `phase` (not `CaseAttached`).
- None of them is in `Routing.category/1` (`shared/application/routing.ex`), so no MCP event reads them.
- **`CaseBlocked` is written only when the phase has no route** (`cases/application/closing.ex`, the last clause of `route/7`). With a `blockedExit` there is only `WorkClosed` and `CaseAdvanced` (or `CaseStalled`); with a `blockedHandoff` the case writes no event.
- **A version that waits is seen only by its author and who approves** (WF5). `WorkflowProposed` and `WorkflowRejected` carry its name.
- To reuse: `ListEvents.shown/6` has one clause per kind; `TejenteWeb.Mcp.Events` one function per event; `router.ex` declares them in a list; `knowledge.work` is the model to copy.
- Decisions to respect: ADR-080, ADR-081, ADR-082, ADR-112, ADR-071 (no leak).

## Alcance

### Dentro

- `CaseBlocked` on every block of the current phase work of a case, with `phase`, `reason` and `route` (`exit`, `handoff` or `none`) and, for an exit, the phase it goes to. With an exit it is written before `CaseAdvanced` or `CaseStalled`. The notice and the handoff of WF30 stay as they are.
- A kind `:workflow` in `Routing.category/1` for the events above except `CaseAttached`, and its clause in `ListEvents`. No claim subscription may match it.
- The MCP event `knowledge.workflow`, with exactly one of `area` or `case`. Payload: `type`, `area`, `workflow`, `case`, `phase` and `summary`; those that do not apply are left out. Never the reason, the name of the case or any text a person wrote other than the name of the phase.
- It needs `knowledge.workflow.read` and `knowledge.work.read`, as `case-get` does.
- Visibility at subscribing and before every read: the area must be visible; a case of an area the caller cannot see answers the same as one that does not exist. `WorkflowProposed` and `WorkflowRejected` reach only who may see that version.
- `help` of `workflow` explains `knowledge.workflow`: how to follow an area or a case, every type of change that may arrive and what each means, the payload and the permissions. The description of the event in `events/list` names the types too. Today `help` says nothing of the MCP events.
- The types come from one list in the code, which the feed, the description and `help` share.
- `docs/SPEC.md` (next free MC and WF ids), `docs/SPEC_INDEX.md`, a note in ADR-082 about `CaseBlocked`, fixtures of the event payloads and `no_leak_world.ex`.

### Fuera

- E-mail (SPRINT-125 and SPRINT-126) and webhooks to trusted systems (another case).
- A filter by phase in the event: the payload says the phase and the agent decides.
- Events of the works of the phases: `knowledge.work` already gives them.
- Writing `CaseBlocked` for cases blocked before this change.

## Plan de implementación

1. Tests first, seen red: the three routes of a block, and the event for an area and for a case.
2. `CaseBlocked` in the three clauses of `route/7`, and its fixture.
3. `Routing`, `ListEvents` and the visibility of versions that wait.
4. `Events` (arguments, permission, `item/2` for a case) and `router.ex`.
5. `help`, docs and the no-leak test.

## Decisiones ya tomadas

- Ricardo, 2026-12-25: every block is told, not only the one with no way out.
- Ricardo, 2026-12-25: agents get the MCP event now; webhooks to trusted systems are another case.
- Settled when planning: the payload carries the name of the phase, which the other events do not do with their data, because without it the agent must ask again after each event. Whoever sees the area already reads it with `case-get`.
- Settled when planning: `area` is enough to follow a workflow, as an area has only one.
- Ricardo, 2026-12-25: the help tells the agent every event there is, and a test keeps it so.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Blocking a phase with an exit, with a handoff and with neither writes one `CaseBlocked` each, with its reason and route — tests in `cases` and `case timing`. Evidence: `case_timing_test.exs` "WF37 …" (exit, exit nobody can do, handoff, no route)
- [x] The owner of the area gets the same notices and handoffs as before — the existing WF29 and WF30 tests pass unchanged. Evidence: WF29/WF30 tests unchanged (only insertions in `case_timing_test.exs`, `cases_test.exs` untouched), green
- [x] Following an area gives start, advance, block, stall, resume, end and cancel, in order, with their phase — MCP test. Evidence: `mcp/workflow_events_test.exs` "following an area gives start, advance, block, stall, resume, end and cancel in order"
- [x] Following a case gives only what happens to that case — MCP test. Evidence: `mcp/workflow_events_test.exs` "following a case gives only what happens to that case"
- [x] `events/subscribe` with `case` posts to the callback when the case changes phase — webhook test. Evidence: `mcp/workflow_events_test.exs` "a webhook posts when the case changes phase"
- [x] Without access to the area, an existing case and an invented one get the same answer; when access is lost, a live webhook ends — tests. Evidence: `mcp/workflow_events_test.exs` "an existing case and an invented one get the same answer" and "losing the area ends a live webhook" (also a stream)
- [x] A member who cannot see a pending version gets no `WorkflowProposed` or `WorkflowRejected`; its author does — test. Evidence: `WF38` tests in `workflow_events_test.exs` and `mcp/workflow_events_test.exs` (new workflow and change of an approved one)
- [x] Neither `area` nor `case`, or both, is refused; a key without one of the two permissions is refused — tests. Evidence: `mcp/workflow_events_test.exs` "neither area nor case, or both, is refused", "a key without one of the two permissions", "a webhook ends when its key loses …"
- [x] A claim subscription to the area gets no notice of a case — test. Evidence: `workflow_events_test.exs` "a claim subscription to the area gets no notice of a case"
- [x] The no-leak test covers the event — `mcp/no_leak_test.exs`. Evidence: `no_leak_world.ex` polls the event; `no_leak_test.exs` 9 passed, with a new MC37 test that it is not empty
- [x] `help` of `workflow` and the description of the event name every type the feed gives, compared with the list of the code: adding a type without its text fails — `help_test.exs`. Evidence: `help_test.exs` "MC37 help of workflow and the description … name every type"

## Verificación

```bash
cd tejente
mix test --stale
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

## Riesgos y límites

- `Events.visible?/2` answers `:ok` when there is neither `claim` nor `area`: a `case` that is not handled there would skip the check.
- Whatever reads the event log (Activity, history) will show more `CaseBlocked`: check that it has words for it.
- Migrations, schema or public API changes: no migration; one more MCP event. To go back, revert.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-26T01:19:16+01:00
- Branch: feat/sprint-122-to-126 (local, shared by the chain SPRINT-122 to SPRINT-126)
- Worktree: tejente-SPRINT-122-126
- Executor agent: sprint-executor
- PR: none (local chain: nothing pushed; what the sprint asks to put in the pull request is below)
- CI: pending, nothing was pushed
- Review: pending
- Merge (commit):
- End:
- Notes / blockers:

### What was done

- `CaseBlocked` on the three routes of `Closing.route/7`, with `phase`, `reason`, `route` and, for an exit, `to`.
  Fixture `knowledge.case_blocked.json`. One stored before, with only `phase`, is still read (tested).
- Category `:workflow` with one list of types (`Routing`, given by `ListEvents.workflow_types/0`), its clauses in
  `ListEvents`, and the MCP event `knowledge.workflow`; description and `help` of `workflow` built from the list.
- SPEC WF37, WF38 and MC37, SPEC_INDEX, a note in ADR-082 and CONTEXT_MAP.

### Decisions of the execution, for review

- **The configuration is read again for this event.** A stream or a webhook keeps the areas and roles of when its
  session was built, so losing the area did not end it (seen red). `knowledge.workflow` loads the configuration of
  the network before each check and read. It costs that load every 5 s per subscription.
- **`events/list` leaves the event out for a key without both permissions** (asked for the chain; the other events
  are listed to every key). The library reads an `allowed_events` list from the session but has no function to set
  it, so the router puts the key in the struct; a test fails if an upgrade stops reading it. Such a key gets "not
  found" from poll, stream, subscribe and unsubscribe, not the name of the permission.
- **Who may see a version** is the rule of `decide`: an approved one, whoever sees the area; else its author and
  who approves. So a `WorkflowProposed` read after the approval reaches everybody who sees the area.
- **Area access is `can_see_area?`**, as `case-get`, not the "internal" item the other events check at subscribing.
- No event log screen shows case events: `history` (area, claim, handoff) and Activity leave the `case:` stream
  out, so no words or translations were needed; a test checks that `history` shows neither the block nor its reason.

### Found, not changed (other events)

- The first point above holds for every other event type: a live webhook or stream checks and reads with the areas
  and roles it had when it was built. A member who loses access keeps receiving until the delivery is rebuilt.
- At subscribing, the other events check an area as an "internal" item, so an area closed by its default
  visibility is accepted (and then reads nothing) while an invented one is refused. Both need a change of their own.

### Evidence

Run on 2026-12-26, `TEJENTE_TEST_S3=off`, Postgres on 5436. From `tejente/`.

- Red first: `case_timing_test.exs` + `workflow_events_test.exs` 14 of 35 failed (no `CaseBlocked`, invalid target);
  `mcp/workflow_events_test.exs` 10 of 12 failed (the two that passed did so because the event did not exist).
  `help_test.exs`, `no_leak_test.exs` and the pending-change tests of WF38 were written after the code and checked
  by breaking it: a type without text fails 6 of `help_test.exs`; without the case check the MC37 test of
  `no_leak_test.exs` fails; without the version check one test of each level fails.
- Nine MCP files plus `webhooks_two_servers_test.exs`: 138 passed. First run 5 failed: the list of names of
  `events_test.exs` (now includes the new one) and the limit of webhook verifications per host, which the new file
  now clears.
- `mix test --stale`: exit 0, no failure (shared 23, contracts 1+1+1, event_bus 36, accounts 248, knowledge 2509
  with 126 excluded, networks 285, web 2251 with 13 excluded). The one commit after it adds tests only; its two
  files pass (12 and 13), as `member_tool_test.exs` does.
- `mix format --check-formatted`, `mix compile --force --warnings-as-errors`, `mix credo --strict` (no issues),
  `scripts/verify_boundaries.sh`, `MIX_ENV=test mix ddd.check_migrations` (no issues): all pass.
- Not run, pending on CI: `scripts/verify.sh` in full (no S3 server here), the full `mix test`, `outbox_e2e` and
  the S3 tests. `gettext.check` not needed: no texts changed.

### Risks

- A backlog: a webhook reads the case of each case event it goes through (one query each), as for works.
- Cases blocked before this change have no `CaseBlocked` for the exit and handoff routes (out of scope).
- A phase work closed `rejected` or `obsolete` leaves the case stuck and tells nothing here (`help` says so).

#### Review

- No blockers. The reviewer ran the whole `tejente_knowledge` app (2510 passed) and the MCP folder (968 passed), with mutations and probes.
- Reproduced in the events that were there before (out of scope, needs its own change): with a webhook or a stream open, a member who loses access to an area keeps receiving `knowledge.change`, `knowledge.work` and `knowledge.custody` until the delivery is rebuilt. `knowledge.workflow` does not have it. `knowledge.handoff` goes by addressee.
- Not reproduced, against what "Found, not changed" says above: a hidden area and an invented one get the same answer at subscribing in every event.
- Accepted as it is: a database that does not answer while the configuration is reloaded ends an open stream of `knowledge.workflow` (the client opens it again); a webhook posts nothing and goes on.
- Cost: a delivery tick loads the configuration twice and a poll three times (12 queries each, about 2.5 ms here), not once as said above.
- Closed on the local branch `feat/sprint-122-to-126`, with no pull request yet: the S3 tests and the complete suites are pending on CI.
- End: 2026-12-26T02:04:18+01:00

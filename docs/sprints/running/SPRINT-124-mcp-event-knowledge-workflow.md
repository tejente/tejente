---
id: SPRINT-124
title: An agent follows a workflow or a case with the MCP event knowledge.workflow
slug: mcp-event-knowledge-workflow
status: running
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

- [ ] Blocking a phase with an exit, with a handoff and with neither writes one `CaseBlocked` each, with its reason and route — tests in `cases` and `case timing`.
- [ ] The owner of the area gets the same notices and handoffs as before — the existing WF29 and WF30 tests pass unchanged.
- [ ] Following an area gives start, advance, block, stall, resume, end and cancel, in order, with their phase — MCP test.
- [ ] Following a case gives only what happens to that case — MCP test.
- [ ] `events/subscribe` with `case` posts to the callback when the case changes phase — webhook test.
- [ ] Without access to the area, an existing case and an invented one get the same answer; when access is lost, a live webhook ends — tests.
- [ ] A member who cannot see a pending version gets no `WorkflowProposed` or `WorkflowRejected`; its author does — test.
- [ ] Neither `area` nor `case`, or both, is refused; a key without one of the two permissions is refused — tests.
- [ ] A claim subscription to the area gets no notice of a case — test.
- [ ] The no-leak test covers the event — `mcp/no_leak_test.exs`.
- [ ] `help` of `workflow` and the description of the event name every type the feed gives, compared with the list of the code: adding a type without its text fails — `help_test.exs`.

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
- Start: 2026-12-26T01:19:16+01:00
- Branch: sprint/sprint-124-mcp-event-knowledge-workflow

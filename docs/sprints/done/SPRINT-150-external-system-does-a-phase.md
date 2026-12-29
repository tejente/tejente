---
id: SPRINT-150
title: An external system does a phase and answers by link
slug: external-system-does-a-phase
status: done
priority: 36
created_at: 2026-12-28
depends_on: [SPRINT-138, SPRINT-149]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [webhooks, workflow, api]
---

# SPRINT-150 — An external system does a phase and answers by link

## Objetivo

A phase of a workflow can be done by an external system: it gets the case with temporary links, and with them it adds information, closes the work so the case goes on, or says it is blocked, without an account or MCP.

## Contexto

Case `case_19d890c2-2ecf-4eb7-8726-df9a9d7ec84c`, planning work `work_1f7fefea-437c-48b0-b903-de4860431231`. Code read at `dev` c1172b7, not run. SPRINT-149 sends the notices and SPRINT-138 brings the notes of a work.

- The responsible of a phase is one of `person`, `agent_of` or `role` (`Phases`, `Cases.Application.Support.responsible/3`, `Work.untouched?/2`, `cases/application/upgrade.ex`, `diagrams/words.ex`).
- Closing the work of the current phase as `done` opens the next one in the same transaction (WF13), so "advance" and "close" are one thing. A phase with a question needs `branch` (WF14); one with `requiresApproval` is closed only by who may decide (WF16, WF55).
- Blocking a phase work takes its `blockedExit` or `blockedHandoff` (WF29, WF30).
- Assignees are members of the network. An external system is not one, and `Context.resolve!` refuses it.
- `Work` is decoded with `struct!`: what is new goes in `detached_fields`.

## Alcance

### Dentro

- **`responsible: {system: id}`** in a phase, with the same rules as `notifies`. Entering the phase always notifies that system, whatever `notifies` says. The work has no assignee and shows the name of the system as who has it, in `work`, `workflow`, the pages and the diagrams.
- The work passes to `in_progress`, and its expected time starts, when the notice is delivered.
- **Links, only in that notice**: `note`, `close` and `block`, with their method, the code and when it ends. The code goes in the `Authorization` header, never in the address.
- **What each one takes** (`PUT`, JSON up to 64 KB):
  - `note`: `text`, up to 2,000 characters, and an optional `id` of the sender to repeat it safely. It adds a note signed by the system.
  - `close`: `reason`, optional `note`, and `branch` when the phase asks. It closes as `done` and the case goes on.
  - `block`: `reason`. It takes the route of a blocked phase.
- **The answer** says the state of the work and of the case, and nothing else.
- **The code** is worth 7 days from the first delivery, for that work and that visit of the phase. It ends before if the work is closed, leaves the phase, or the system is disabled or loses the area. It is signed by the server, so a retry carries the same one, and is not stored.
- **Repeating** a `close` or `block` that was done answers the same and does nothing. If somebody else ended the work: 409, saying it has ended. A wrong, ended or foreign code: always the same 401.
- **A phase that needs approval**: `close` answers 409 `approval_required`; the system leaves its note and a person closes. The notice says so and carries no `close`.
- **When it goes wrong**: if the notice is not delivered in 48 hours or the code ends with the work open, the owner of the area gets a handoff. "Send again" in the page of the system, and `workflow case-resend` (`requestId`, `id`) by who decides in the area, give a new code and end the previous one.
- A system that is not active or not allowed when the case reaches the phase leaves it stalled, as WF17.
- The owner of the area can always close, block or give the work to somebody by hand.
- Forbidden data of the area is refused in notes and reasons (WK12). 60 requests by minute and code; wrong codes are limited by IP.
- Tool description, `help`, `calls/1`, the page for whoever receives the notices with an example of each answer. `docs/SPEC.md`, its index, `docs/CONTEXT_MAP.md` and the next free ADR.

### Fuera

- Rewriting the title or the description of the work.
- Attaching files or claims by link, starting or cancelling cases, and closing as `rejected`.
- An account of its own for the system to come in by MCP.

## Plan de implementación

Tests first in each step.

1. The new responsible in the template, the case, the upgrade of version and the diagrams.
2. The code: signature, end and generation.
3. The three use cases, with an authority that reaches that work only.
4. The endpoints and their limits.
5. Handoffs, resend, texts, docs and captures.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat): the notice carries temporary endpoints, with a code and only for that case, to continue, close or block; and only in the phases assigned to that system.
- Shown to Ricardo, who did not object: information is added as a note instead of rewriting the description, 7 days, the code in a header, repeating is safe, and a phase that needs approval is closed by a person.
- Settled while planning, not asked:
  - "Continue" and "close" are the same link, since closing is what moves the case.
  - The authority of an answer is the code, never an actor with permissions: it reads nothing and touches no other work.
  - History and events name the system, with its id, as who did it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A case with a phase of a system goes from start to end with only its answers: note, close and next phase opened with its handoff — HTTP test. **Evidence:** XP5 XP6 in `external_phase_test.exs`, over HTTP.
- [x] A notice of a phase of somebody else carries no link or code — test over the bytes. **Evidence:** XP3, XP9 in `system_phase_notice_test.exs`.
- [x] Two equal `close` at once, or one repeated later, open one next phase and answer the same — test with two connections. **Evidence:** XP10 in `postgres/system_phase_test.exs`, two connections.
- [x] The code of a work does nothing on another work, another visit, another network, after 7 days, after a resend, or with the system disabled: same 401 — tests. **Evidence:** XP9 in `system_phase_answer_test.exs`, `system_phase_notice_test.exs` and over HTTP.
- [x] With a branch, `close` without it is refused saying what is missing, and with it goes the right way — test. **Evidence:** XP6.
- [x] With `requiresApproval` the system cannot close or leave by the blocked exit — tests. **Evidence:** XP8.
- [x] `block` takes `blockedExit` or `blockedHandoff` as when a person does it — tests. **Evidence:** XP7.
- [x] Not delivered in 48 hours, or ended without an answer, tells the owner once; the resend works and the old code does not — tests with a fake clock. **Evidence:** XP11, XP12 in `system_phase_owner_test.exs` and `system_phase_review_test.exs`.
- [x] The code is in no log, table, event, page or MCP answer — tests. **Evidence:** XP13; no test reads a rendered page for the code, which is never stored.
- [x] `case-upgrade` to and from a phase of a system moves or keeps the work by the rules of WF57 and WF58 — tests. **Evidence:** XP14 in `system_phase_test.exs`.
- [x] The release before reads works, cases and versions with a system without failing — test over the stored data. **Evidence:** XP15 in the store contracts, over the stored fields; the release before was not run.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No test calls an address outside the machine.
- By hand, before the merge: Ricardo looks at the captures of a work and a case held by a system, and at the diagram; a small receiver on this machine runs one whole case.

## Riesgos y límites

- What could break: closing and blocking a phase, which are shared with people and agents; `pending`, which must not show these works as anybody's.
- What must not be touched: who may close by hand (WK2, WF16) and the lease of agents.
- Known limits: whoever holds the code can answer for the system until it ends; changing the signing key of the server ends the codes already sent.
- Migrations: yes, expand only.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-29
- Branch: `feat/external-systems`, one for SPRINT-148 to 151
- Worktree: `../tejente-external-systems`
- Executor agent: sprint-executor (sonnet)
- PR: https://github.com/tejente/tejente/pull/71
- CI: not run
- Review: sprint-reviewer, two passes: 4 blockers, then none. Four minor points of the second pass were fixed afterwards (640aa6b), read by the orchestrator and not reviewed again
- Merge (commit): none
- End: 2026-12-29
- Notes / blockers: local checks passed; `mix test --stale` in knowledge and web in two parts. Not run: S3, `outbox_e2e`, `:timing`, `scripts/verify.sh` as a whole. During a rolling deploy the release before does not understand a phase of a system: do not create them until every node is updated (ADR-143)
- Start: 2026-12-29
- Branch: `feat/external-systems`, one for SPRINT-148 to 151
- End: 2026-12-29T14:29:54+01:00

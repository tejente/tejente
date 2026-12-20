---
id: SPRINT-063
title: Workflow timing, blocked routes and the case panel
slug: workflow-timing-blocked-and-panel
status: done
priority: 78
created_at: 2026-12-19
depends_on: [SPRINT-062]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [workflow, work, mcp]
---

# SPRINT-063 — Workflow timing, blocked routes and the case panel

## Objetivo

A case that is late or blocked is visible and has an owner, and a person sees on the web in which phase each case stands and who has it.

## Contexto

Expected time counts from the moment the work is taken; being late is a freshness signal, not a punishment. A block is a route with an owner, not a dead state. Precedent for the overdue sweep: `Work.Application.NotifyOverdue`.

- Related work: `work_f12254ea-bfb2-4760-90c8-d06b08a92158`
- Related document: `document_e9a30d33-5f2c-4d37-a9a5-9df282f1bda2` (custody, the agreed proposal)
- Previous decision to respect: one intention per tool (`claim_b6f5a277-e807-4ac4-9331-8b70a6716df4`).

## Alcance

### Dentro

- Expected time per phase: overdue work is more urgent in `pending` and the case shows as delayed; the template chooses between returning it to `open` for the role or only telling.
- Blocked exit per phase: a rescue phase, a return to an earlier declared phase, or a handoff to a person or role.
- One periodic sweep for all cases, not one process per case.
- Web screen (read only): cases per area, current phase, who it waits for, history with durations, and a simple diagram of the phases with advance and block arrows.
- Gettext `en` and `es`, accessibility tests as the other screens.

### Fuera

- Editing templates on the web.
- Webhooks and e-mail.
- Rendering as a weave recipe (`work_950184ae`).

## Plan de implementación

1. Spec first: `WF` requirements and ADR.
2. Domain: overdue and blocked transitions, pure, with tests using the Clock port.
3. Sweep in the existing scheduler, pending source changes.
4. LiveView screen and diagram (server-rendered, no new JS dependency).
5. Acceptance test: block with exit and overdue phase.

## Decisiones ya tomadas

- Three sprints, in this order (Ricardo, 2026-12-19).
- No webhooks and no e-mail in the first version: only handoffs inside Tejente (Ricardo, 2026-12-19).
- A yes/no branch is in the first version; no parallelism and no free loops (Ricardo, 2026-12-19; work).
- Expected time counts from the pick-up (work).
- The panel is for reading; templates are changed by talking to an agent (work).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A phase past its expected time shows as overdue in `pending` and the case as delayed, once — test with a fake clock.
  - Evidence: `case timing › WF26`, `WF27 WF28 marks a late phase once, urgent in pending and the case delayed` (fake clock), `WF27 reopen…`; `scripts/verify.sh` all green.
- [x] Each blocked exit kind creates its work or handoff; returning to an earlier phase does not break idempotency — test.
  - Evidence: `case timing › WF29` (rescue phase, return to an earlier phase with the same request repeated, stall, approval) and `WF30` (person, role, owner fallback), `case tools › WF29 WF30 WF31` over MCP; `scripts/verify.sh` all green.
- [x] The screen shows phase, responsible and durations, and nothing of areas the person cannot see — LiveView test.
  - Evidence: `cases live › WF32` (four tests: late and blocked recognisable, durations, history and diagram, nothing of a hidden area nor unapproved text).
- [x] `mix gettext.check` and the accessibility tests pass.
  - Evidence: `scripts/verify.sh` all green, with `gettext.check: extracted, merged and translated` and `screens accessibility › AX2 Cases`.

## Verificación

Exact commands, run inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

- What to test by hand / with the agent: open the screen of a simulation network with one late and one blocked case
- Expected result: both are recognisable and say who they wait for
  - Covered by `apps/tejente_web/test/tejente_web/live/cases_live_test.exs` on a simulation network; not opened by hand.

## Riesgos y límites

- What could break: `pending` urgency and the scheduler
- What must not be touched under any circumstances: real networks and production; acceptance runs on a simulation network, never Laura's.
- Migrations, schema or public API changes: yes — additive columns; a revert leaves them unused.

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
- Start: 2026-12-20T01:22:12+01:00
- Branch: sprint/sprint-063-workflow-timing-blocked-and-panel
- Review: first pass 1 blocker (assign+block dropped the next handoff); fixed in 5a8b6c7 with the owner notice and the lost lateness; verify.sh all green; checked by the orchestrator.
- Decisions (brain-fra): a block with no route notifies the area owner.
- Note: claimed on the sprint branch, not on dev, because local dev held an unpushed commit that is not part of the chain.
- PR: https://github.com/tejente/tejente/pull/4
- End: 2026-12-20T01:29:52+01:00

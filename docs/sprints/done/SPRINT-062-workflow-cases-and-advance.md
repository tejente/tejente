---
id: SPRINT-062
title: "Workflow cases: start a case and advance phase by phase on close"
slug: workflow-cases-and-advance
status: done
priority: 79
created_at: 2026-12-19
depends_on: [SPRINT-061]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [workflow, work, mcp]
---

# SPRINT-062 — Workflow cases: start a case and advance phase by phase on close

## Objetivo

A case started on a workflow creates the work of its first phase, and closing each phase work creates the next one with its handoff until the case ends.

## Contexto

A case is a light living file: name, workflow and the version it was born with, current phase, and everything it produces. It ends in that version. Today work assignees are members only (`Work.Domain.Work`); assigning a phase to a role is new and builds on the claim and lease of SPRINT-060.

- Related work: `work_f12254ea-bfb2-4760-90c8-d06b08a92158`
- Related document: `document_e9a30d33-5f2c-4d37-a9a5-9df282f1bda2` (custody, the agreed proposal)
- Previous decision to respect: one intention per tool (`claim_b6f5a277-e807-4ac4-9331-8b70a6716df4`).

## Alcance

### Dentro

- `workflow` actions `case-start`, `case-search`, `case-get`, `case-attach`, `case-cancel`, `status`.
- A phase work is a normal work linked to its case and phase; `work` keeps its intention.
- Automatic advance on close, in the same transaction, idempotent; yes/no branch chosen when closing.
- Role as responsible: the work is born open for the role; who takes it becomes its assignee and moves it to `in_progress`; returning it to `open` gives it back to the role.
- A phase with `requires_approval` is closed only by a key with the `decide` capability; history records who approved and when.
- `case-attach`: claims, custody documents and pointers hang from the case.
- `case-cancel` closes its open works with a reason.

### Fuera

- Expected time, overdue and blocked routes, screens (SPRINT-063).
- Literal fragments of documents (`work_6f50f620`).
- Moving a running case to a newer version.
- Webhooks and e-mail.

## Plan de implementación

1. Spec first: `WF` requirements and ADR.
2. Case aggregate and pure advance function (phase, outcome, branch) → next work or end.
3. Store and migration, with a unique key on case, phase and visit.
4. Role responsible on works: domain, pending source and claim.
5. Advance hooked into `work close` inside its unit of work.
6. MCP actions, help catalog, no-leak battery, acceptance test of the four-phase example.

## Decisiones ya tomadas

- Three sprints, in this order (Ricardo, 2026-12-19).
- No webhooks and no e-mail in the first version: only handoffs inside Tejente (Ricardo, 2026-12-19).
- A yes/no branch is in the first version; no parallelism and no free loops (Ricardo, 2026-12-19; work).
- Approval means a key with the `decide` permission, from an agent or the web (Ricardo, 2026-12-19).
- A case is born with one version of the workflow and ends in it (work).
- If the responsible cannot see the area of the case, the advance does not happen and the area owner is told (work).
- Whoever can create works in the area starts a case; its starter or the area owner cancels it (proposed in planning; approved with this sprint).
- A phase work closed as `rejected` or `obsolete` does not advance: the case stays on that phase (proposed in planning; approved with this sprint).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The four-phase example runs start to end; each phase sends its handoff to the right responsible — acceptance test.
  - Evidence: `cases › WF13 WF14 the four phases run to the end, each with its handoff` and `case tools › WF13 WF14 WF15 WF16 WF21 a case runs to the end with two agents`; `scripts/verify.sh` green.
- [x] Closing twice, or two concurrent closes, create one next work — concurrency test.
  - Evidence: `cases › WF13 closing again…`, `…closings at the same time…`, `case tools › WF13 two closings at the same time…` (PostgreSQL), `case store › WF13` (unique key); `scripts/verify.sh` green.
- [x] `accepts` and `does not accept` lead to two different works — test.
  - Evidence: `cases › WF14 yes and no lead to two different works`, `case flow › WF14`; `scripts/verify.sh` green.
- [x] A role phase is taken by one holder; a second agent is refused while the lease lives — test.
  - Evidence: `cases › WF15` (three tests), `case tools`; `scripts/verify.sh` green.
- [x] A key without `decide` cannot close a `requires_approval` phase; the approver is in the history — test.
  - Evidence: `cases › WF16` (two tests), `case tools › WF16`, `work live › WF14 WF16`; `scripts/verify.sh` green.
- [x] A case keeps its version after the template changes — test.
  - Evidence: `cases › WF18` (new version and archived); `scripts/verify.sh` green.
- [x] Cancelling leaves no open work of the case — test.
  - Evidence: `cases › WF20`, `case tools › WF19 WF20`; `scripts/verify.sh` green.

## Verificación

Exact commands, run inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

- What to test by hand / with the agent: start a case on a simulation network and close its phases with two agents
- Expected result: the case ends and `case-get` shows each phase, who did it and how long it took
  - Covered by the automated acceptance `apps/tejente_web/test/tejente_web/mcp/case_tools_test.exs` (MCP over HTTP, a network of simulation, two agent keys of different members); not run by hand.

## Riesgos y límites

- What could break: `work close`, `pending` and the SPRINT-060 claim
- What must not be touched under any circumstances: real networks and production; acceptance runs on a simulation network, never Laura's.
- Migrations, schema or public API changes: yes — additive migration and new tool actions; a revert leaves phase works as plain works.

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
- Start: 2026-12-19T23:56:13+01:00
- Branch: sprint/sprint-062-workflow-cases-and-advance
- Review: first pass 1 blocker (ack took a role work from another key's live lease); fixed in 1149771 and checked by the orchestrator; verify.sh all green.
- Decisions (brain-fra): no case-resume action in this sprint (a stalled or rejected case can only be cancelled); status stays as counts per workflow.
- PR: https://github.com/tejente/tejente/pull/3
- End: 2026-12-20T00:38:39+01:00

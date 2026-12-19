---
id: SPRINT-061
title: "Workflow templates: the phases of an area, approved by its owner"
slug: workflow-templates
status: done
priority: 80
created_at: 2026-12-19
depends_on: [SPRINT-060]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [workflow, work, mcp]
---

# SPRINT-061 — Workflow templates: the phases of an area, approved by its owner

## Objetivo

An area can have one workflow template, a matrix of phases, that agents create and read over MCP and that only takes effect when the owner of the area approves it.

## Contexto

A workflow chains plain works; it does not replace them. A template is a channel of instructions for agents, so changing it needs approval and the previous version stays live until then. Precedent for versions approved with `decide`: skill versions (ADR-058) and pointer revisions (ADR-061).

- Related work: `work_f12254ea-bfb2-4760-90c8-d06b08a92158`
- Related document: `document_e9a30d33-5f2c-4d37-a9a5-9df282f1bda2` (custody, the agreed proposal)
- Previous decision to respect: one intention per tool (`claim_b6f5a277-e807-4ac4-9331-8b70a6716df4`).

## Alcance

### Dentro

- Module `workflows` in the `knowledge` context: template and version, one template per area.
- Phase fields: name, responsible (person, agent of a person, or role), what it asks to close, work title and description template, next phase or yes/no branch, expected time, blocked exit, `requires_approval`.
- Tool `workflow` with `list`, `get`, `create`, `update`, `archive`; approval and rejection of a version through `decide`; a pending decision for the area owner.
- Validation on save: unknown phase, unreachable phase, cycle (except a declared blocked exit back to an earlier phase), more than two branches, responsible that does not exist.
- Visibility of the area applies; the no-leak battery covers the new tool.

### Fuera

- Cases, works and automatic advance (SPRINT-062).
- Timing, blocked behaviour and screens (SPRINT-063).
- Webhooks, e-mail, visual editor.

## Plan de implementación

1. Spec first: requirements `WF1…` in `docs/SPEC.md`, an ADR (next free number), `CONTEXT_MAP.md` and `GLOSSARY.md`.
2. Pure aggregate and validation in `workflows/domain`, with tests per rule.
3. Store port, in-memory double, Ecto store and migration (schema `knowledge`, keyed by `network_id`, RLS as the other tables).
4. Use cases, `decide` integration and pending source.
5. MCP tool: schemas, router, help catalog, `no_leak_world.ex`.

## Decisiones ya tomadas

- Three sprints, in this order (Ricardo, 2026-12-19).
- No webhooks and no e-mail in the first version: only handoffs inside Tejente (Ricardo, 2026-12-19).
- A yes/no branch is in the first version; no parallelism and no free loops (Ricardo, 2026-12-19; work).
- One workflow per area; two ways of working are two subareas (work).
- Its own aggregate, not an entity type, because it needs versions and approval (proposed in planning; approved with this sprint).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A `create` leaves a pending version that `get` does not serve as live until the owner approves it — test.
  - Evidence: `workflows_test.exs` "WF1 a create leaves a pending version that get does not serve as live" and "WF1 once the owner approves it …".
  - Evidence: `workflow_tools_test.exs` "WF1 an agent creates the four-phase proposal, the owner approves, get returns it" (over MCP).
- [x] An `update` keeps the previous version live until approval; a rejection leaves it unchanged — test.
  - Evidence: `workflows_test.exs` "WF2 an update keeps the previous version live …" and "WF2 a rejection leaves the live version unchanged".
  - Evidence: `workflow_tools_test.exs` "WF2 an update waits and a rejection leaves the live version".
- [x] Each validation rule refuses the template with a message naming the phase — domain tests.
  - Evidence: `workflow_phases_test.exs` (12 `WF3` tests: unknown, unreachable, cycle, blocked exit, more than two branches, responsible).
- [x] A second workflow in the same area is refused — test.
  - Evidence: `workflows_test.exs` "WF4 a second workflow in the same area is refused, proposed or active".
  - Evidence: `workflow_store_test.exs` "WF4 the database holds one open workflow per area …" (partial unique index).
- [x] A member who cannot see the area does not learn the workflow exists — no-leak test green.
  - Evidence: `mcp/no_leak_test.exs` green with `workflow` reads, writes and `decide wfv_` in `NoLeakWorld.calls/1`.
  - Evidence: `workflows_test.exs` and `workflow_tools_test.exs` "WF5 who does not see the area …".

## Verificación

Exact commands, run inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

- What to test by hand / with the agent: on a simulation network, create the four-phase proposal example with an agent and approve it
- Expected result: `workflow get` returns the four phases, the branch and version 1
- Done by automated test, not by hand: `mcp/workflow_tools_test.exs` "WF1 an agent creates the four-phase proposal …" runs it over MCP on a simulation network the test creates.

## Riesgos y límites

- What could break: the `decide` use case, which already handles several kinds of target
- What must not be touched under any circumstances: real networks and production; acceptance runs on a simulation network, never Laura's.
- Migrations, schema or public API changes: yes — one additive migration; roll back by reverting the release, the new tables stay unused.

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
- Start: 2026-12-19T23:09:54+01:00
- Verification: `mix format --check-formatted && scripts/verify.sh` -> `verify: all green` (web 474 + 958, core 1492, 0 failures).
- Branch: sprint/sprint-061-workflow-templates
- Review: first pass 1 blocker (unapproved name served after archive); fixed in 65f2159 and checked by the orchestrator; verify.sh all green.
- Decisions (brain-fra): the executor's seven judgement calls are kept; existing full keys and OAuth read/write connections gain the workflow permissions, as with pointers.
- PR: https://github.com/tejente/tejente/pull/2
- End: 2026-12-19T23:48:10+01:00

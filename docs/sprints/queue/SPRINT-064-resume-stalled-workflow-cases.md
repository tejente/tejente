---
id: SPRINT-064
title: Resume a stuck workflow case
slug: resume-stalled-workflow-cases
status: queue
priority: 50
created_at: 2026-12-20
depends_on: [SPRINT-063]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [workflow, work, mcp]
---

# SPRINT-064 — Resume a stuck workflow case

## Objetivo

The owner of an area can put a stuck case back to work, without cancelling it and losing its history.

## Contexto

A case stays `open` with no work anybody can do in two situations, and today its only way on is `case-cancel` (ADR-081, "Consequences"). Resume was left out of SPRINT-061 to SPRINT-063 on purpose.

- **Stalled** (WF17): the next phase had no responsible who exists and sees the area. `case.stalled.phase` is that next phase; `case.phase` is still the one already closed.
- **Closed without advancing** (WF13): the work of `case.phase` was closed `rejected` or `obsolete`.

A blocked work is not stuck in this sense (it has its route, WF29 and WF30, and can leave `blocked`).

- Code (read at `origin/dev` ed77814): `apps/tejente_knowledge/lib/tejente/knowledge/cases/` (`domain/case.ex`, `application/{closing,support,start,cancel}.ex`), `apps/tejente_web/lib/tejente_web/mcp/{workflow,schemas}.ex`.
- Previous decision to respect: a case follows the version it was born with (WF18); one intention per tool.

## Alcance

### Dentro

- `workflow case-resume` (`requestId`, `id`), only for who decides in the area (`Support.owner?`, delegates included), with `knowledge.workflow.read` and `knowledge.work.write`.
- It opens a new visit of the stuck phase (`stalled.phase` when stalled, else `case.phase`), after checking the responsible again, and clears `stalled`. The handoff goes out after the transaction, as in `case-start`.
- Refusals, with nothing written: the case is `done` or `cancelled`, its current work is still open, or the responsible is still unavailable (`responsible_unavailable`, naming the phase and the reason).
- The history of the case records `resumed`, and the web panel shows it (`en` and `es`).
- `help`, the tool description, the schema and the no-leak world know the action.

### Fuera

- Automatic retry (see the decisions).
- Choosing another responsible or another phase when resuming, or moving the case to a newer version. **Known limit:** if the version of the case names a person who left for good, resume keeps refusing and the case can only be cancelled. A role phase is fixed by granting the role; a person, by giving them back access to the area.
- A button on the web: the panel stays read only.
- Telling the owner again, or listing stuck cases in `pending`.

#### Candidate small items (not in this sprint unless the user adds them)

- **`pending` refuses `types: ["skill_update"]` (verified).** The schema of `pending` offers it (`mcp/schemas.ex`), but `@values` in `mcp/tool_kit.ex` lacks it. `ToolKit.input(%{"types" => ["skill_update"]})` answers `{:error, "types has an unknown value"}`, while `["workflow"]` converts. Fix: add the value, plus a test that every value of that enum converts. XS. `test/support/no_leak_world.ex` already sends this filter; probably the no-leak test misses it because both networks get the same error.

## Plan de implementación

1. Spec first: WF33 to WF36 in `docs/SPEC.md`, ADR-083 (supersedes the "no way on" consequence of ADR-081), `docs/CONTEXT_MAP.md` if it lists case events.
2. Before the domain change, check every path that closes a phase work and confirm each one records it on the case step; "stuck" is decided from the case, so a path that does not would be missed.
3. Domain, tests first: a pure function that says which phase is stuck (or why the case cannot resume) and a `resume` mutator that clears `stalled` and notes `resumed`; the new visit uses `Case.next_visit/2`.
4. Use case `Cases.Application.Resume`: idempotency key `case_resume`, re-read under `uow.in_area`, `Support.responsible/3`, `Support.open_phase/7`, event `CaseResumed` (freeze its payload in `test/fixtures/events/`), then `Notify.run` as `Start` does.
5. Edge: action in `mcp/workflow.ex`, enum in `mcp/schemas.ex`, `mcp/help/catalog.ex`, `mcp/router.ex`, `calls/1` of `test/support/no_leak_world.ex`.
6. Panel: an `entry_text` clause for `resumed` in `live/cases_live.ex` and gettext.

## Decisiones ya tomadas

- Resume was left out of SPRINT-061 to SPRINT-063 on purpose.
- A stuck case is resumed by hand with `case-resume`; rejected: leaving it as is, and retrying automatically when members or permissions change (user, 2026-12-20).
- The starter of a case does not resume it unless they also decide in the area (from the proposal: "for the area owner").

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A stalled case, once the responsible sees the area, resumes into `stalled.phase` with one new work, `stalled` cleared and its handoff sent; also after a stall coming from a blocked exit (WF29) — test `cases › WF33`.
- [ ] A case whose phase work was closed `rejected`, and one closed `obsolete`, resume into the same phase with `visit` 2; closing that work `done` then advances as usual — test `cases › WF34`.
- [ ] `case-resume` is refused, writing nothing, on a `done` or `cancelled` case, on one whose work is open, while the responsible is unavailable, and to anybody but who decides in the area; a reader who does not see the area gets `not_found` — test `cases › WF35`.
- [ ] A repeated `requestId` returns the same result, and two resumes leave one work — test `cases › WF35` and `case store › WF35`.
- [ ] Over MCP the action needs `knowledge.workflow.read` and `knowledge.work.write`, `help` explains it, and no leak covers it — `case tools › WF36`, `no leak › NL1`.
- [ ] The panel shows the `resumed` entry in `en` and `es` — test `cases live › WF36`; `mix gettext.check` passes.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- What could break: `case-get` and the panel on a new history kind. An earlier release may not load a case that holds `resumed`: check how the codec decodes history kinds and write the answer in ADR-083.
- What must not be touched under any circumstances: real networks and production; tests run on simulation networks.
- Migrations, schema or public API changes: no migration expected (the unique key on case, phase and visit already covers the new visit); public API: one new MCP action, additive.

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

---
id: SPRINT-064
title: Resume a stuck workflow case
slug: resume-stalled-workflow-cases
status: done
priority: 50
created_at: 2026-12-20
depends_on: [SPRINT-063]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [workflow, work, mcp, pending]
---

# SPRINT-064 — Resume a stuck workflow case

## Objetivo

The owner of an area can put a stuck case back to work, without cancelling it and losing its history, and `pending` tells them there is one to resume.

## Contexto

A case stays `open` with no work anybody can do in two situations, and today its only way on is `case-cancel` (ADR-081, "Consequences"). Resume was left out of SPRINT-061 to SPRINT-063 on purpose.

- **Stalled** (WF17): the next phase had no responsible who exists and sees the area. `case.stalled.phase` is that next phase; `case.phase` is still the one already closed.
- **Closed without advancing** (WF13): the work of `case.phase` was closed `rejected` or `obsolete`.

A blocked work is not stuck in this sense (it has its route, WF29 and WF30, and can leave `blocked`).

- Code (read at `origin/dev` ed77814): `apps/tejente_knowledge/lib/tejente/knowledge/cases/` (`domain/case.ex`, `application/{closing,support,start,cancel}.ex`), `apps/tejente_web/lib/tejente_web/mcp/{workflow,schemas}.ex`.
- `pending` (`apps/tejente_knowledge/lib/tejente/knowledge/pending/`): one module per type under `application/sources/`, registered in `application/sources.ex`; today no source reads cases. Closing a phase work as `rejected` or `obsolete` emits no case event, only `WorkClosed`.
- Previous decision to respect: a case follows the version it was born with (WF18); one intention per tool.

## Alcance

### Dentro

- `workflow case-resume` (`requestId`, `id`), only for who decides in the area (`Support.owner?`, delegates included), with `knowledge.workflow.read` and `knowledge.work.write`.
- It opens a new visit of the stuck phase (`stalled.phase` when stalled, else `case.phase`), after checking the responsible again, and clears `stalled`. The handoff goes out after the transaction, as in `case-start`.
- Refusals, with nothing written: the case is `done` or `cancelled`, its current work is still open and no resume opened it, or the responsible is still unavailable (`responsible_unavailable`, naming the phase and the reason).
- **Already resumed:** when the open work of the case was opened by a resume, a `case-resume` with another `requestId` (two at once included) is not an error: it answers `already_resumed: true` with the `case_id`, the `work_id` and the phase, writes nothing and sends no handoff. Both are decided on the re-read under `uow.in_area`, so the unique key on case, phase and visit never surfaces.
- **Handoff after the commit:** a retry with the same `requestId` runs `Notify.run` again from the stored result, as `case-start` does: a handoff that failed is sent, one already sent is not repeated.
- **Stuck cases in `pending`:** a new type `case`, one item per stuck case, for who decides in the area (delegates included), urgency `blocks`. It is closed with `workflow case-resume` (`requestId`), with `case-cancel` as the other action. "Stuck" is the same pure function `case-resume` uses. The item leaves when the case is resumed or cancelled, and stays while the responsible is unavailable. The type is added to the schema of `pending`, to `@values` of `mcp/tool_kit.ex` and to the web panel that lists pending items.
- The history of the case records `resumed`, and the web panel shows it (`en` and `es`).
- `help`, the tool description, the schema and the no-leak world know the action.

### Fuera

- Automatic retry (see the decisions).
- Choosing another responsible or another phase when resuming, or moving the case to a newer version. **Known limit:** if the version of the case names a person who left for good, resume keeps refusing and the case can only be cancelled. A role phase is fixed by granting the role; a person, by giving them back access to the area.
- A button on the web: the panel stays read only.
- Sending the owner a new handoff or notice about a stuck case: `pending` is how they find it.

## Plan de implementación

1. Spec first: WF33 to WF36 in `docs/SPEC.md`, a new PN id for the `case` type (and PN10, the order of types), the next free ADR (supersedes the "no way on" consequence of ADR-081), `docs/CONTEXT_MAP.md` if it lists case events.
2. Before the domain change, check every path that closes a phase work and confirm each one records it on the case step; "stuck" is decided from the case, so a path that does not would be missed.
3. Domain, tests first: a pure function that says which phase is stuck (or why the case cannot resume) and a `resume` mutator that clears `stalled` and notes `resumed`; the new visit uses `Case.next_visit/2`.
4. Use case `Cases.Application.Resume`: idempotency key `case_resume`, re-read under `uow.in_area`, `Support.responsible/3`, `Support.open_phase/7`, event `CaseResumed` (freeze its payload in `test/fixtures/events/`), then `Notify.run` as `Start` does; the already-resumed answer comes from the history (`resumed` records the work it opened).
5. Pending, tests first: `sources/case.ex` registered in `sources.ex`, updated on the case events and on `WorkClosed`; check that a tray built before the upgrade gets the new type.
6. Edge: action in `mcp/workflow.ex`, enum in `mcp/schemas.ex`, `mcp/help/catalog.ex`, `mcp/router.ex`, `calls/1` of `test/support/no_leak_world.ex`, and the `case` type of `pending`.
7. Panel: an `entry_text` clause for `resumed` in `live/cases_live.ex` and gettext.

## Decisiones ya tomadas

- Resume was left out of SPRINT-061 to SPRINT-063 on purpose.
- A stuck case is resumed by hand with `case-resume`; rejected: leaving it as is, and retrying automatically when members or permissions change (user, 2026-12-20).
- The starter of a case does not resume it unless they also decide in the area (from the proposal: "for the area owner").
- A second resume with a different `requestId` answers "already resumed" with the existing work, with no unique key error and no duplicate (user, 2026-12-20).
- Stuck cases show in `pending`: resuming by hand only works if somebody knows a case is waiting (user, 2026-12-20).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A stalled case, once the responsible sees the area, resumes into `stalled.phase` with one new work, `stalled` cleared and its handoff sent; also after a stall coming from a blocked exit (WF29) — test `cases › WF33`.
- [ ] A case whose phase work was closed `rejected`, and one closed `obsolete`, resume into the same phase with `visit` 2; closing that work `done` then advances as usual — test `cases › WF34`.
- [ ] `case-resume` is refused, writing nothing, on a `done` or `cancelled` case, on one whose work is open and was not opened by a resume, while the responsible is unavailable, and to anybody but who decides in the area; a reader who does not see the area gets `not_found` — test `cases › WF35`.
- [ ] A repeated `requestId` returns the same result, and sends the handoff that failed the first time, once — test `cases › WF35`.
- [ ] Two resumes with different `requestId`, one after the other and at the same time, leave one work; the second answers `already_resumed: true` with that work, writes nothing and sends no handoff — test `cases › WF35` and `case store › WF35`.
- [ ] A stalled case and one closed without advancing are each one `case` item of `pending` for who decides in the area, and for nobody else; resuming or cancelling removes it; a tray built before the upgrade lists it — test `pending › <new PN id>`.
- [ ] `pending` accepts `types: ["case"]` and every value of that enum converts in `ToolKit.input` — test `case tools › WF36`.
- [ ] Over MCP the action needs `knowledge.workflow.read` and `knowledge.work.write`, `help` explains it, and no leak covers it — `case tools › WF36`, `no leak › NL1`.
- [ ] The panel shows the `resumed` entry in `en` and `es` — test `cases live › WF36`; `mix gettext.check` passes.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- What could break: `case-get` and the panel on a new history kind. An earlier release may not load a case that holds `resumed`: check how the codec decodes history kinds and write the answer in that ADR.
- A new source in `pending` runs for every network and every stored tray: it reads only the open cases of the areas the actor decides.
- What must not be touched under any circumstances: real networks and production; tests run on simulation networks.
- Migrations, schema or public API changes: no migration expected (the unique key on case, phase and visit already covers the new visit); public API: one new MCP action, the `already_resumed` answer and one new value of `pending` types, all additive.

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
- Start: 2026-12-20T13:17:22+01:00
- Branch: sprint/sprint-064-resume-stalled-workflow-cases
- Executor agent: sprint-executor
- Commits: 3c472d3 (spec, ADR-087), bbe3b57 (use case), db3ad49 (MCP, pending, panel)
- Verification: `TEST_DB_SUFFIX=_s064 scripts/verify.sh` — `verify: all green (272s)`
- Notes: the `case` source of `pending` also asks for `knowledge.work.read` (as `case-get`); `test/fixtures/events` of `tejente_knowledge` is new (the web one is compared as a whole by `AR9`).
- PR: https://github.com/tejente/tejente/pull/11
- End: 2026-12-20T13:37:25+01:00

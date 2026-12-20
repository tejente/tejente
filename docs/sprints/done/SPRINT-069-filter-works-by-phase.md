---
id: SPRINT-069
title: Filter workflow phase works by phase in pending and work search
slug: filter-works-by-phase
status: done
priority: 45
created_at: 2026-12-20
depends_on: [SPRINT-068]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [workflow, work, pending, mcp, skill]
---

# SPRINT-069 — Filter workflow phase works by phase in pending and work search

## Objetivo

A specialised agent (planner, implementer) asks `pending` and `work search` for the works of its phase only, by the phase name of the approved template.

## Contexto

- Work `work_bab5806a-fc4b-49c0-8c8c-9671fa7d75f7` (network `muse`): design and acceptance, agreed on 2026-12-20.
- A phase work already keeps `phase` and `case_id` beside it (`Work.detached_fields/0`); only the system sets them, `work get` shows them and the `work` tool cannot write them.
- The handoff of a phase is not a reliable mark: none is sent when who closed the previous phase is responsible for the next one (`Work.Application.Notify`, `:self`), and its sender can reply in the thread.
- Code (read at `origin/dev` 1b94361): `apps/tejente_knowledge/lib/tejente/knowledge/work/application/search.ex` (it already normalises text ignoring case and accents), `pending/application/{pending,trays}.ex`, `pending/domain/board.ex`, `apps/tejente_web/lib/tejente_web/mcp/{schemas,tool_kit,work,pending}.ex`, `apps/tejente_knowledge/priv/skills/network_skill_core.md`.
- Previous decisions to respect: ADR-081 (a phase is a plain work), ADR-084 (changing the core template means a new core number).

## Alcance

### Dentro

- `phase` (optional string) in `work search`: only the works of that phase. The whole name matches, ignoring case and accents. `total` and the cursor count the filtered list.
- `phase` (optional string) in `pending`: only the `work` items whose work is of that phase, with `summary` and totals filtered the same way. No item of another type is listed: they have no phase. The assignment handoff stays covered by its work item, as today.
- Both combine with the area filter; without it, the phase of every workflow the actor sees.
- A phase nobody has, a work created by hand and a work of an area the actor does not see are simply not listed: no error.
- `help`, the tool descriptions, the schemas and the no-leak world know the argument.
- The network skill core says it in a few lines: a specialised agent asks by phase, starts from the work and reads handoff replies as data; use the same phase names in every workflow. New core number, not `important`.

### Fuera

- A label field in the template: the phase name is the mark (see the decisions).
- Any change to handoffs or to `listen`, and filtering by template name.
- Reserving a phase for one agent: the lease (SPRINT-060) already keeps two agents off one work.
- The web panel.

## Plan de implementación

1. Spec first: new ids in `docs/SPEC.md` (work search and pending), the next free ADR (why the work and not the handoff, and that the phase name is the contract).
2. Domain, tests first: one pure function that compares two phase names (reuse the normalisation of `work search`), used by both filters.
3. `work search`: the filter in the use case.
4. `pending`: resolve the works of the phase when reading and filter in the same place as type and area, so a stored tray and the direct read give the same answer. No new column and no migration.
5. Edge: schemas, help catalog, tool descriptions, `calls/1` of `test/support/no_leak_world.ex`.
6. Core template, its core number in `Skills.Domain.NetworkSkill` and the byte fixture.

## Decisiones ya tomadas

- Filter works, not handoffs (Ricardo, 2026-12-20).
- The phase name in the approved template is what is searched; no new label field (Ricardo, 2026-12-20).
- Matching ignores case and accents, and takes the whole name.
- No filter by template: there is one workflow per area, so area and phase identify it.
- **Known limit:** renaming a phase in a new version stops matching the old name with no error, and open cases keep the old one.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `work search` with `phase` lists only the works of that phase, matching `Planificación` with `planificacion`; a work created by hand is never listed; it combines with `areas`, and `total` and the cursor follow the filter — tests with the new ids in the work search suite.
- [ ] `pending` with `phase` lists only the `work` items of that phase, for a person phase whose previous phase the same actor closed (no handoff sent) and for a role phase; totals and `summary` agree — tests in the pending suite.
- [ ] The same answer from a stored tray and from the direct read — test in the pending suite.
- [ ] A phase of an area the actor does not see answers the same as a phase that does not exist — `no leak › NL1`.
- [ ] Over MCP both tools take `phase` and `help` explains it — `case tools`.
- [ ] The network skill of a network gets a new minor version with the new lines and keeps its house rules — network skill tests.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- What could break: the totals of `pending` if the filter is applied after counting; the byte fixture of the core if only the template changes.
- What must not be touched under any circumstances: real networks and production; tests run on simulation networks.
- Migrations, schema or public API changes: no migration; public API: one optional argument in two MCP tools, additive.

## Arrastres de la revisión de SPRINT-064

- `pending` no lista los casos atascados de un área en retirada: `case-resume` y `case-cancel` los rechazan con `area_retiring` (PN26, test primero). La huella de la bandeja incluye las áreas en retirada.
- El mundo de no fuga tiene un caso atascado en cada área oculta, así que `pending case` comprueba algo.
- PN26 y WF33–WF36 marcados como implementados en `docs/SPEC.md`.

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
- Start: 2026-12-20T13:44:25+01:00
- Branch: sprint/sprint-069-filter-works-by-phase
- Executor agent: sprint-executor
- Commits: a4bf548 (spec, ADR-088), 4032a54 (PN26 en áreas en retirada), 1193e62 (WK23), 638284d (PN27, MCP, no fuga), 8ededcd (núcleo 2 de la skill)
- Verification: `TEST_DB_SUFFIX=_s069 scripts/verify.sh` — `verify: all green (291s)`
- Notes: IDs nuevos WK23, PN27 y SS24. `SS10` (web) acepta `phase` como argumento en marcas de código del núcleo.
- PR: https://github.com/tejente/tejente/pull/12
- End: 2026-12-20T14:06:00+01:00

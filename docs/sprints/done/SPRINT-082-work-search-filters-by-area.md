---
id: SPRINT-082
title: work search filters by area
slug: work-search-filters-by-area
status: done
priority: 70
created_at: 2026-12-21
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: XS
tags: [mcp]
---

# SPRINT-082 — work search filters by area

## Objetivo

`work search` with `area` returns only the works of that area, as its description and its `help` already say, so an agent does not take the works of every area for those of one.

## Contexto

- Case `case_965140b4-18f5-48d7-88d1-6b8adea28417`, planning work `work_27fab2ba-d74b-4a36-b3ea-8d1f046b1516` (agreed design).
- Code read at `dev` d273b71. Read what earlier sprints merged before touching shared files.
- Seen on the deployed 0.5.0+build.2: `area: "ideas"` answered 75 works of several areas; `areas: ["ideas"]`, the 10 right ones.
- Cause, read and not executed: `apps/tejente_knowledge/lib/tejente/knowledge/work/application/search.ex` reads only `cmd[:areas]`.
- The searches of entities and pointers already take both: `List.wrap(cmd[:areas]) ++ List.wrap(cmd[:area])`.
- No leak: the search is already limited to the areas the actor sees.

## Alcance

### Dentro

- `work search` takes `area`, `areas` or both; both together are the union.
- An `area` that does not exist or the actor does not see answers `area_not_found`, as `areas` does.
- WK4 in `docs/SPEC.md` and the moduledoc of the use case say so.

### Fuera

- Refusing fields of another action, `state` in `search` included (SPRINT-083).
- Tool schemas, descriptions, `help/catalog.ex` and `hints.ex`: they already announce `area`.

## Plan de implementación

1. Tests prefixed `WK4`, in `work_test.exs` (use case) and `work_tools_test.exs` (over MCP); see them fail.
2. Read both arguments in the use case, as the entity search does.
3. Update WK4 and the moduledoc.

## Decisiones ya tomadas

User, 2026-12-21:
- `area` filters for real; it is not refused.
- This goes in its own sprint, before the wider check.

Settled while planning, following the entity and pointer searches:
- `area` and `areas` together are the union, not an error.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Over MCP, with works in two areas, `area` returns only those of that area and `total` counts only them — test that fails on the code before this sprint.
- [ ] `area` plus `areas` returns the union, with no work repeated — test.
- [ ] An unknown area and one the actor does not see give the same `area_not_found` — test.
- [ ] Without `area` or `areas` the answer does not change — existing WK4 tests pass unmodified.
- [ ] No file under `lib/tejente_web/mcp/` changes — diff review.

## Verificación

Inside `tejente/` with the test database reachable (`mix deps.get` first: the checkout may miss `resvg`):

```bash
scripts/verify.sh
```

## Riesgos y límites

- An agent that sent `area` and got every area now gets only that one: it is the fix.
- What must not be touched under any circumstances: real networks and production.
- Migrations or schema changes: none.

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
- Start: 2026-12-21T22:53:18+01:00
- Branch: sprint/sprint-082-work-search-filters-by-area
- PR: https://github.com/tejente/tejente/pull/26
- End: 2026-12-21T23:07:56+01:00

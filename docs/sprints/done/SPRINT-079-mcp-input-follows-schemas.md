---
id: SPRINT-079
title: "MCP: the input converter follows the schemas"
slug: mcp-input-follows-schemas
status: done
priority: 60
created_at: 2026-12-21
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [mcp]
---

# SPRINT-079 — MCP: the input converter follows the schemas

## Objetivo

Every value and argument a tool schema advertises is accepted by the server, so an agent can page `explore` pointer lists, and a test stops the two from drifting again.

## Contexto

- Case `case_18598802-3a76-43b2-8b00-e7a687a32014`, planning work `work_4506cc5c-5768-4e92-a51d-a5302512811a` (agreed design).
- Code read at `dev` 1c0e8ae. Read what earlier sprints merged before touching shared files.
- All paths are under `tejente/apps/tejente_web/`. ADR-049 (input errors) and ADR-053 (plain schemas, `help`).
- Existing checks: `test/tejente_web/mcp/help_test.exs`, `schema_keys_test.exs`.

## Alcance

### Dentro

- `ToolKit` derives the accepted enum values and keys from `Schemas` instead of the hand written `@values` and
  `@keys` lists. What no schema declares stays listed apart, with a comment saying who needs it.
- A test converts every enum value of every schema through the converter, for the fields it turns into atoms.
- `explore` with `mode: to_review` and `list: pointers` or `pointer_revisions` works.
- `help` of `decide`: `channel`, `level`, `audience` and `deadline` are optional fields of `approve`.
- A test fails when a schema field appears in no action of its `help` entry.
- The moduledoc of `Schemas` no longer says 12 tools.

### Fuera

- Moving definitions between files (SPRINT-080, SPRINT-081).
- Any other change of what a tool accepts or answers; `hints.ex`.

## Plan de implementación

1. Spec first: the next free R-id in `docs/SPEC.md`, a note under the next free ADR.
2. Test over MCP for the two pointer lists, see it fail.
3. Value and help field tests, see them fail; derive the lists in `ToolKit`; fix the `decide` entry.
4. `ToolKit.input/2` and its output camel case have callers besides the tools: check each one still works.

## Decisiones ya tomadas

User, 2026-12-21:
- The converter is derived from the schemas; no hand kept list of enum values.
- A live bug found while planning: `ReviewQueue` supports both pointer lists and the converter rejects them.
  Read from code and an old build, not executed: reproduce it first.
- `decide` help gets the four fields in `approve`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Both pointer lists page over MCP — test.
- [ ] Every advertised enum value converts — test that fails on the code before this sprint.
- [ ] A value added to a schema needs no change in `ToolKit` — test or review of the derivation.
- [ ] A schema field missing from `help` fails a test — test.
- [ ] No atom is created from user text — review.
- [ ] `tools/list` is unchanged — compared before and after, result in the PR.

## Verificación

Inside `tejente/` with the database up (`mix deps.get` first: the checkout may miss `resvg`):

```bash
scripts/verify.sh
```

## Riesgos y límites

- A value some caller relied on and no schema declares would stop converting: list the difference between the old and derived sets in the PR.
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
- Start: 2026-12-21T20:21:45+01:00
- Branch: sprint/sprint-079-mcp-input-follows-schemas
- Decisions of the executor: keys no schema declares (`role_id`, `type_name`) stay in `@undeclared_keys` of `ToolKit`
  (the narrowest option: nothing that was accepted stops being accepted). The values stay global across the
  converted fields, as before; only the source changed. No product doubt.
- PR: https://github.com/tejente/tejente/pull/22
- End: 2026-12-21T20:45:04+01:00

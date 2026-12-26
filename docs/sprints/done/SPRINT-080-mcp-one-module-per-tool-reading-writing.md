---
id: SPRINT-080
title: "MCP: one module per tool, reading and writing"
slug: mcp-one-module-per-tool-reading-writing
status: done
priority: 50
created_at: 2026-12-21
depends_on: [SPRINT-079, SPRINT-075]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [mcp]
---

# SPRINT-080 — MCP: one module per tool, reading and writing

## Objetivo

Each reading and writing tool is defined in one file, so adding or changing an action is done there plus in the code that runs it.

## Contexto

- Case `case_18598802-3a76-43b2-8b00-e7a687a32014`, planning work `work_4506cc5c-5768-4e92-a51d-a5302512811a` (agreed design).
- Code read at `dev` 1c0e8ae. Read what earlier sprints merged before touching shared files.
- All paths are under `tejente/apps/tejente_web/`. ADR-049 (input errors) and ADR-053 (plain schemas, `help`).
- Existing checks: `test/tejente_web/mcp/help_test.exs`, `schema_keys_test.exs`.

## Alcance

### Dentro

- A definition module per tool for the tools of the `reading()` and `writing()` groups of `help/catalog.ex`.
- `Schemas`, `Help.Catalog` and `router.ex` take those tools from the modules; shared field helpers in one place.
- The other two groups keep working as they are.

### Fuera

- Changing what any tool accepts, answers or says; a DSL or code generator; `hints.ex`.

## Plan de implementación

1. Dump `tools/list` and every `help` answer (tool and action) before touching anything.
2. Move one tool, compare, commit; then the rest in small commits.
3. Short ADR (next free) on where a tool is defined; update `AGENTS.md` or `CLAUDE.md` if they say otherwise.

## Decisiones ya tomadas

User, 2026-12-21:
- The definition of a tool is one module with its schema, its description and its `help` entry (with examples).
  No new DSL: plain functions, as today.
- `tools/list` and every `help` answer are compared before and after, during the migration only; no permanent
  snapshot test.
- `hints.ex` and the tool code stay where they are.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] No schema, description or help text of those tools remains in `schemas.ex`, `help/catalog.ex` or `router.ex` — review.
- [ ] `tools/list` and `help` are identical before and after — diff in the PR, empty.
- [ ] The existing MCP tests pass unchanged, except for module names — diff review.

## Verificación

Inside `tejente/` with the database up (`mix deps.get` first: the checkout may miss `resvg`):

```bash
scripts/verify.sh
```

## Riesgos y límites

- A large move of text: a lost word changes what agents read; the comparison is what catches it.
- Do not run while another sprint edits tool definitions.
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
- Start: 2026-12-22T00:16:18+01:00
- Branch: sprint/sprint-080-mcp-one-module-per-tool-reading-writing

## Executor notes

- Definitions live in `lib/tejente_web/mcp/definitions/` (`Mcp.Definitions.<Tool>`), not under `Mcp.Tools`,
  which is the code that runs them. `Definitions.modules/0` is the list; SPRINT-081 adds its tools there,
  moves the rest of the helpers it needs to `Definitions.Fields` and `Definitions.Entry`, and replaces the
  `Schemas.tools()` / `Catalog.entries()` merges.
- Annotations (`read_only`, `destructive`, ...) and the declaration order stay in `router.ex`: they are
  wiring, and `tools/list` follows that order.
- Until SPRINT-081, the coordination `help` entry of `pending` passes `Schemas.input(:pending)` to
  `Entry.one/5`.
- Comparison: over HTTP, five key profiles, `tools/list`, every `help` call and every input error, plus the
  internal schemas, help entries and router tools. Object key order of maps with more than 32 keys differs
  between two runs of the unchanged base, so the comparison sorts object keys; array order and text are
  compared as they are, and raw sizes match byte for byte.
- Pre-existing, left as it is: `whoami` accepts unknown arguments, unlike the other tools.
- Two phrases remain in the old files because other tools say the same: "The nextCursor of the previous
  page." (`schemas.ex`) and "Pass nextCursor as cursor for the next page." (`pending` in `catalog.ex`).
- PR: https://github.com/tejente/tejente/pull/28
- End: 2026-12-22T00:38:34+01:00

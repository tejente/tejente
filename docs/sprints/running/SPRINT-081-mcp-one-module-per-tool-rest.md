---
id: SPRINT-081
title: "MCP: one module per tool, coordination and administration"
slug: mcp-one-module-per-tool-rest
status: running
priority: 50
created_at: 2026-12-21
depends_on: [SPRINT-080]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [mcp]
---

# SPRINT-081 — MCP: one module per tool, coordination and administration

## Objetivo

Every tool is defined in one file and the three large definition files no longer hold tool text.

## Contexto

- Case `case_18598802-3a76-43b2-8b00-e7a687a32014`, planning work `work_4506cc5c-5768-4e92-a51d-a5302512811a` (agreed design).
- Code read at `dev` 1c0e8ae. Read what earlier sprints merged before touching shared files.
- All paths are under `tejente/apps/tejente_web/`. ADR-049 (input errors) and ADR-053 (plain schemas, `help`).
- Existing checks: `test/tejente_web/mcp/help_test.exs`, `schema_keys_test.exs`.

## Alcance

### Dentro

- Definition modules for the `coordination()` and `administration()` tools.
- Remove `schemas.ex` and `help/catalog.ex`, or leave them only as the list of modules and shared helpers.
- The list of tools is written once; a test fails when a tool lacks schema, description, help or route.

### Fuera

- Changing what any tool accepts, answers or says; a DSL or code generator; `hints.ex`.

## Plan de implementación

1. Dump `tools/list` and every `help` answer before touching anything.
2. Move one tool, compare, commit.
3. Remove what is left; add the test of completeness; update `docs/`.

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

- [ ] Each of the tools has one definition module and no tool text lives elsewhere — review.
- [ ] `tools/list` and `help` are identical before and after — diff in the PR, empty.
- [ ] A tool without one of its parts fails a test — test.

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
- Start: 2026-12-22T00:47:42+01:00
- Branch: sprint/sprint-081-mcp-one-module-per-tool-rest

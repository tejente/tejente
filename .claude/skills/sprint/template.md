---
id: SPRINT-000
title: "Short, concrete sprint title"
slug: short-sprint-title
status: queue            # queue | running | blocked | done
priority: 50             # Higher number = sooner. 100 critical, 50 normal, 10 someday
created_at: 2026-12-17
depends_on: []           # Sprint IDs that must be in done/ before starting
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true         # false = open PR and wait for human review
max_fix_rounds: 2        # Fix rounds after review or a failed CI run
estimated_size: M        # XS | S | M | L — if L, it probably needs splitting
tags: []
---

# SPRINT-000 — Short, concrete sprint title

## Objetivo

One or two sentences: what will be working when this sprint ends and for whom.
If it does not fit in two sentences, the sprint is too big: split it.

## Contexto

Why this is done now. Links to Tejente claims, issues, custody documents or
previous decisions the agent must read before touching code.
Anything the agent needs to know that is not in the repo goes here.

- Related claim / document:
- Previous decision to respect:

## Alcance

### Dentro

- What this sprint does, as a checkable list.
- Every point should be verifiable when finished.

### Fuera

- What this sprint explicitly does NOT do, even if it looks related.
- Refactors, improvements or cleanups left for another sprint.

## Plan de implementación

Steps in order. Every step should leave the repo green (it compiles and the
tests pass) so it can be committed safely.

1. Step 1 — what is created or changed and where.
2. Step 2 — …
3. Step 3 — …

## Decisiones ya tomadas

So the agent does not have to invent or ask them:

- Decision 1:
- Decision 2:

## Preguntas abiertas

If any remain, the sprint is not ready for `queue/`: the orchestrator will
move it to `blocked/` as soon as it detects one. Leave it empty or resolve it
first.

- (ninguna)

## Criterios de aceptación

Every criterion must be verifiable by a review agent without opinions:
a passing test, a command with expected output, an observable behaviour.

- [ ] Criterion 1 — how it is checked:
- [ ] Criterion 2 — how it is checked:
- [ ] Criterion 3 — how it is checked:

## Verificación

Exact commands the executor must run and leave green before opening the PR:

```bash
# example
mix test
mix format --check-formatted
```

And, if applicable, a manual or behaviour check:

- What to test by hand / with the agent:
- Expected result:

## Riesgos y límites

- What could break:
- What must not be touched under any circumstances:
- Migrations, schema or public API changes: yes / no — if yes, how it is rolled back:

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

---
id: SPRINT-157
title: Indexes that the large network proves useful
slug: proven-indexes
status: running
priority: 42
created_at: 2026-12-29
depends_on: [SPRINT-156]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [performance, database, migrations]
---

# SPRINT-157 — Indexes that the large network proves useful

## Objetivo

The queries that read a whole table of the network to return a few rows go through an index, shown by their plan.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

Candidates, by reading the queries against the migrations:

- `events`: no index by (network, seq), used by `read_after` and `head`, nor one for the recent ones by type.
- `handoffs`: only the primary key; `list` filters inside `data` by sender, recipient, writer and end.
- `work_items`: `data @> ANY(…)` for the open works of the claims found, in every search with results.
- `document_fragments`: `vector_id`, asked for in each search by meaning.
- `usage_log`: `$2 = ANY(areas)` and `$3 = ANY(result_ids)`.
- `documents`: content inside `versions` and end of custody. `claims`: `vault_ref`.
- `lexical_index`: whether its GIN is used at all (SPRINT-156).

Under row level security only leakproof conditions enter an index. Equality of text and comparison of dates and numbers on **real columns** should; conditions that take the value out of `data` with `->>` are not expected to, even with an index on the expression, and neither are `@>` and `&&`, which are not leakproof in Postgres 17.11. SPRINT-156 gives the plans.

## Alcance

### Dentro

- For each candidate, one of three results in `docs/PERFORMANCE.md`: index added, query or table changed, or left out, with the plan before and after.
- Plain indexes on columns that exist, created concurrently as the project rules say.
- Where the value lives in `data`: a real column or a small side table written in the same transaction as the object, filled for the old rows in batches, and read only once it is full. At most for handoffs and for the claims of a work; the rest is noted for another sprint.
- If the search by words does not use its GIN: the finding and the options written as a proposed ADR (the next free one). It is not changed here.

### Fuera

- Marking functions as leakproof, or loosening row level security: it is a decision of security.
- Vector index settings.
- Removing indexes.

## Plan de implementación

Tests first in each step.

1. Baseline of the candidates from the report of SPRINT-156.
2. The plain indexes; measure.
3. Handoffs and claims of a work, with contract tests that compare with the present query.
4. Measure again with the command of SPRINT-156; write the results.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: an index that its plan does not use is not kept, since each one makes writes slower.
- Settled while planning, not asked: a person reviews it, because it changes tables of production.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Each index added appears in the plan of its query, run as `tejente_app` — report of a local run of SPRINT-156.
- [ ] `read_after`, `head` and the fragments by vector read no more than ten times the rows they return — the same report.
- [ ] The lists of handoffs and of works give the same as before with old rows not yet filled, half filled and filled — contract tests.
- [ ] `MIX_ENV=test mix ddd.check_migrations` passes, with `migrations.lock` updated — CI.
- [ ] The no-leak battery (ADR-071) passes unchanged.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: a concurrent build that fails leaves an invalid index: drop it first, as `20270114100000` does. Writing events costs a little more for each index.
- What must not be touched: applied migrations, policies and roles.
- Migrations: yes, only expand; the previous release keeps working while they run. A column is read in the same release only if it is full, else the old query is used. Public API: no change.
- Rollback: go back to the previous release; the indexes and columns may stay.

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
- Start: 2026-12-29T20:10:46+01:00
- Branch: perf/sql-reads

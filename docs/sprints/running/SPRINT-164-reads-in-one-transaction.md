---
id: SPRINT-164
title: The reads of one operation share a transaction
slug: reads-in-one-transaction
status: running
priority: 30
created_at: 2026-12-29
depends_on: [SPRINT-155, SPRINT-160, SPRINT-161]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [performance, database, isolation]
---

# SPRINT-164 — The reads of one operation share a transaction

## Objetivo

An operation that makes several reads opens and closes the database once, not once for each read.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `shared/infrastructure/sql.ex`: a read outside a unit of work opens a transaction, sets network and role, asks, resets and commits: by reading, about 8 round trips for one answer.
- Reads inside a unit of work of the same network already share it (`in_network`), so the way exists.
- The danger is in what goes in the middle. Rule 7 forbids calls to the model, the embedder or the vault while a transaction holds locks, and one that only reads would still hold a connection of the pool (ADR-075) during the call.

## Alcance

### Dentro

- A way to group reads: one transaction, read only, of one network, with the setting made once.
- It is used in stretches with no external call: the start of a request (member and configuration) if they share the repo, the dressing of the results of `search` after the judge, `pending`, `review_queue` and the lists.
- An external call inside a group fails in tests, with a message that names it.
- An ADR (the next free one) that says when to group and when not, with the numbers of before and after.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- Grouping reads of different repos.
- Writes and units of work.
- Named prepared statements or state of the session: they do not go with PgBouncer in transaction mode (ADR-075).
- A read of the whole operation at one instant: the level of isolation does not change.

## Plan de implementación

Tests first in each step.

1. The group, with tests of isolation, nesting and errors.
2. The guard against external calls.
3. Use it place by place, looking at the count.
4. The ADR and the numbers.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: the last one, because the sprints before it take away reads that then need no grouping.
- Settled while planning, not asked: a person reviews it, because it touches the isolation between networks.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] In a group of 5 reads, begin, setting and commit are sent once — count test of statements.
- [ ] A group of one network never reads another, also nested, after an error and when the connection is used again — tests as `tejente_app` with two networks.
- [ ] A write inside a group is refused by Postgres — test.
- [ ] A call to the model, the embedder or the vault inside a group fails in tests — one test for each.
- [ ] `search`, `pending` and `review_queue` send fewer statements, with the numbers in `docs/PERFORMANCE.md` — the table of SPRINT-155.
- [ ] The no-leak battery (ADR-071) passes unchanged.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: a connection held for longer. A group has the time limit of a normal query and never waits for something outside.
- An error of one read ends the transaction: code that today goes on after a failed read must stay out of the group.
- What must not be touched: the policies, `TenantGuard` and how the role is set and reset.
- Migrations: no. Public API: no change. Rollback: revert.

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
- Start: 2026-12-30T01:11:38+01:00
- Branch: perf/sql-reads

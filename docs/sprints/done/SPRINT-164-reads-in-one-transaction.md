---
id: SPRINT-164
title: The reads of one operation share a transaction
slug: reads-in-one-transaction
status: done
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

- [x] In a group of 5 reads, begin, setting and commit are sent once — count test of statements. **Evidence:** PF38: 9 statements for 5 reads, one of each.
- [x] A group of one network never reads another, also nested, after an error and when the connection is used again — tests as `tejente_app` with two networks. **Evidence:** PF39, as `tejente_app` with two networks: nested, after an error and with a pool of one connection. The review added a throw, an exit, a time limit and a killed process on a real pool.
- [x] A write inside a group is refused by Postgres — test. **Evidence:** PF38: `read-only transaction`.
- [x] A call to the model, the embedder or the vault inside a group fails in tests — one test for each. **Evidence:** PF40, one test for each; in production it only logs a warning (ADR-149).
- [x] `search`, `pending` and `review_queue` send fewer statements, with the numbers in `docs/PERFORMANCE.md` — the table of SPRINT-155. **Evidence:** 12 areas: `search` 82 to 42 statements, `review_queue` 96 to 40, `pending` 243 to 63 and, from its tray, 146 to 34.
- [x] The no-leak battery (ADR-071) passes unchanged. **Evidence:** `no_leak_test` is not in the diff; passed.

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

- Worktree: `../tejente-sql-reads`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-155 to SPRINT-164, from the branch `perf/sql-reads`
- CI: not run
- Review: sprint-reviewer, one pass over the sprint and over the ten together: no blockers; its two points on the time limit were added to ADR-149
- Merge (commit): none
- Notes / blockers: For the person who reviews it: `Sql.read_only`, `group_of` and `in_network`; `pending.ex` and `review_queue.ex`, restructured; a write inside a group now fails, and the review found none in the grouped paths; the 15 s limit covers a whole group. The start of a request is not grouped: it is in another repo and has no transaction today. In the review, the whole suites: knowledge 3816, web 1483 and 1166 passed. `ingest_repeats_test` (EV16) failed once in the run of the executor and passed alone and in the review. Not run: S3, CI
- Start: 2026-12-30T01:11:38+01:00
- Branch: perf/sql-reads
- End: 2026-12-30T01:53:06+01:00

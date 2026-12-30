---
id: SPRINT-155
title: Count the queries of each operation
slug: query-counts
status: done
priority: 50
created_at: 2026-12-29
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [performance, tests, measurement]
---

# SPRINT-155 — Count the queries of each operation

## Objetivo

For each important operation there is a written number of queries, with little and with more data, and a test that fails when it grows.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- Several tests already count by the telemetry of the repo (`who_knows_queries_test.exs`, `net_scope_test.exs`, `mcp/pending_tray_tools_test.exs`, `live/work_waiting_live_test.exs`), each with its own helper.
- One simple read through `Sql` is several statements: begin, the network and role, the query, the reset and commit (`shared/infrastructure/sql.ex`). So two numbers matter: reads of tables and statements sent.
- Operations suspected of growing with the data: `search`, `explore`, `get_claim`, `list_claims`, `review_queue`, `list_pending` (also `count_only`), the lists of skills, documents, works, cases, pointers and entities, `whoami`, `pending`, one round of a tray and one of the scheduled processes.

## Alcance

### Dentro

- One shared test helper that counts, for the repos of the contexts, reads of tables and statements sent, and can say which query repeats. The tests above use it.
- One table of operations: each runs in a world with 2 and with 12 of what it lists, and its two numbers are asserted exactly.
- Those that grow today are written as they are, marked as known to grow, with the sprint that fixes them. The test fails if they grow more, and also if they stop growing without the mark being taken off.
- The idle round: what a network with no change costs in the listener of the trays and in one tick of the scheduled processes.
- The numbers are written to `docs/PERFORMANCE.md`, with the commit, and how to read them.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- Improving any operation.
- Times and query plans: SPRINT-156.
- A production dashboard.

## Plan de implementación

Tests first in each step.

1. The helper, with a test of its own; move the existing tests to it.
2. The world and the table of operations, in groups: search, review and trays, lists.
3. The idle round.
4. `docs/PERFORMANCE.md` and the spec.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: counts and not times in the suite, because they do not depend on the machine.
- Settled while planning, not asked: 12 and not hundreds of items, to keep the suite fast; SPRINT-156 looks at volume.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Every operation named in the context is in the table with 2 and 12 items — the test of the table. **Evidence:** `query_counts_test.exs`: 42 rows, names equal to `Operations.all()`; passed with 5 seeds, and with 3 more in the review.
- [x] Adding one read per item to an operation makes its test fail and names the repeated query — a test of the helper with a made-up operation. **Evidence:** `query_count_test.exs`, PF6: `repeated 2x -> 12x: SELECT data FROM knowledge.claims ...`.
- [x] The four existing tests that count pass with the shared helper and the same numbers. **Evidence:** they pass with `QueryCount`, assertions unchanged; checked in the review against `a956b6d`.
- [x] `docs/PERFORMANCE.md` has the numbers of the commit and which operations grow — reading it against the test. **Evidence:** written on the product code of `7dc2882`; the review compared the rows with the test and added up the idle minute.
- [x] The added tests take less than 60 s together with `nice -n 15` and 4 schedulers — duration printed by the local run. **Evidence:** 3.8 s and 0.03 s.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: tests that count may see queries of other processes. Count only those of the processes of the test.
- What must not be touched: code outside `test/` and `docs/`.
- Migrations: no. Public API: no change. Rollback: revert.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: `../tejente-sql-reads`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-155 to SPRINT-164, from the branch `perf/sql-reads`
- CI: not run
- Review: sprint-reviewer, one pass: no blockers; its three notes on the text of `PERFORMANCE.md` were applied by the orchestrator
- Merge (commit): none
- Notes / blockers: `mix test --stale` of the web app (first run, so all of it): 1552 and 1087 passed. Knowledge: only the files touched. Not run: S3, `outbox_e2e`. `whoami`, `index_claim_aliases` and `pointer_health` grow and no sprint of the queue fixes them. There are 18 scheduled processes, not 17
- Start: 2026-12-29T16:53:25+01:00
- Branch: perf/sql-reads
- End: 2026-12-29T17:19:41+01:00

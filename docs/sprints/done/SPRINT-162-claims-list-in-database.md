---
id: SPRINT-162
title: The list of claims reads only its page
slug: claims-list-in-database
status: done
priority: 32
created_at: 2026-12-29
depends_on: [SPRINT-155, SPRINT-156]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [performance, claims, lists]
---

# SPRINT-162 — The list of claims reads only its page

## Objetivo

Listing twenty claims of a large network stops loading all of them.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `search/application/list_claims.ex` loads every claim of the network, or of the area, and then filters, counts, orders and cuts.
- It is hard to move whole to SQL: who sees a claim is decided in the domain (`Context.can_see?`), and the keywords ignore accents with a function of Elixir.
- `search/application/get_claim.ex` loads all the proposals of the area to show those about one claim, and `ingest/application/run_imports.ex` all the proposed ones.

Respect PG1 to PG6, PF1 and the cursors that agents already hold.

## Alcance

### Dentro

- What can be decided in SQL with the same result (areas read, state, type, owner, dates) is filtered there.
- The list reads light rows (id and what is needed to order, filter and decide visibility), and loads whole only the claims of the page.
- The total is still that of what the actor sees, with visibility decided by the same domain function over the light rows.
- The proposals about one claim, and those of one import, are asked for by claim and by import.
- Nobody sees more or less than today: same items, order, totals, cursors and texts.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- Moving visibility or the folding of accents to SQL.
- The other lists: SPRINT-163.
- New filters or orders.

## Plan de implementación

Tests first in each step.

1. Tests that compare with the present list over a world with all visibilities, every filter, order and cursor.
2. The light read, in the port and both adapters.
3. The list over it.
4. `get_claim` and imports.
5. Update the counts, and one local run of SPRINT-156.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: light rows and not a page made in SQL: a page in SQL needs the rule of visibility in two places, which is how a leak begins. It still reads one light row for each claim that passes the filters.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] For each filter, order and visibility, the pages, totals and cursors are those of before — comparison test with generated worlds. **Evidence:** `claim_list_answers_test`: 90 claims, 6 members, every filter and 4 orders, saved with the code of before; the review ran it on a copy of the old code.
- [x] A cursor given by the previous release goes on from the same place — test with saved cursors. **Evidence:** the same test goes on from more than 100 saved cursors.
- [x] A page of 20 loads at most 20 whole claims — count test of the rows decoded. **Evidence:** PF32 in `claim_list_rows_test`: 20 whole claims at most, in memory for every order and in Postgres.
- [x] With 100 000 claims, the report shows fewer buffers and less time than before, both written in `docs/PERFORMANCE.md` — local run of SPRINT-156. **Evidence:** 2 133 ms to 314 ms; shared and temporary buffers together 66 733 to about 15 500. The shared ones alone do not go down (15 073), because every claim that passes the filters is still visited: said in `docs/PERFORMANCE.md`.
- [x] The no-leak battery (ADR-071) passes unchanged. **Evidence:** `no_leak_test` is not in the diff; passed.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: totals and cursors, which agents and screens use.
- What must not be touched: `Context.can_see?`.
- Migrations: no. If the light read needs a column, it is noted for another sprint. Public API: no change. Rollback: revert.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: `../tejente-sql-reads`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-155 to SPRINT-164, from the branch `perf/sql-reads`
- CI: not run
- Review: sprint-reviewer, one pass: no blockers; two wording points, one corrected
- Merge (commit): none
- Notes / blockers: Lowering the shared buffers needs the fields as columns with an index that covers them: a migration, for another sprint. A page may come shorter if a claim changes between the two reads; the next cursor is still right. Proposals of one import still read every proposal of the network. `--stale`: knowledge 3785, web 1461 and 1165 passed; accounts, networks and event_bus not run again. Not run: S3, CI
- Start: 2026-12-29T23:28:27+01:00
- Branch: perf/sql-reads
- End: 2026-12-30T00:03:30+01:00

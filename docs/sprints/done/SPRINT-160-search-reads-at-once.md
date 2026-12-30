---
id: SPRINT-160
title: A search reads its notices and links at once
slug: search-reads-at-once
status: done
priority: 43
created_at: 2026-12-29
depends_on: [SPRINT-155]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [performance, search]
---

# SPRINT-160 — A search reads its notices and links at once

## Objetivo

A search with ten results costs the same number of queries as one with two.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `search/application/search.ex`: each result asks for its notices one by one (`state_notice`, `cause_notice`).
- `pointers/application/answers.ex`: for each linked pointer, the pointer, its entity and its revisions; for the card of an entity it loads every active pointer.
- `entities/application/targets.ex`: one read for each link of the entities named in the question.
- `documents/application/evidence.ex`: a document for each fragment found.
- `who_knows` already reads apart from this (`Search.assess/3`, SPRINT-147) and `ReviewQueue` reads its gaps at once: both are models to follow.

## Alcance

### Dentro

- Those four places read what they need in one query for each kind of thing, by the `get_many` of the stores.
- Where a store has no such read (revisions of several pointers, open disputes of several claims), it is added to the port, to both adapters and to the contract suite.
- The pointers of an entity are asked for by entity.
- Nobody sees more or less than today: same items, order, totals, cursors and texts.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- The ranking, the judge and the texts for the agent.
- `explore`: SPRINT-161.
- Indexes: SPRINT-157.

## Plan de implementación

Tests first in each step.

1. Notices of the results.
2. Pointers and their entities.
3. Links of the named entities and evidence.
4. Update the counts of SPRINT-155 and take their marks off.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: `get_claim` gains from it where it shares the code, and nothing else is changed there.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] `search` makes the same number of reads with 2 and with 12 results that have a dispute, a cause, a pointer, a named entity with links and evidence — the table of SPRINT-155. **Evidence:** `query_counts_test`: `search` 28/110 to 16/16 reads, by documents only 39/134 to 23/23, `get_claim` 20/52 to 12/12; the marks are off.
- [x] The full answer is the same as before in a world with all of them, also with things the actor does not see — test that compares with a saved answer taken before the change. **Evidence:** `batched_reads_answers_test`, saved from the code of `45e99dc`, before the change, in memory and in Postgres, for three people; the review ran it again on a copy of the old code.
- [x] The new reads pass the contract suite in memory and in Postgres. **Evidence:** `contract_test` in memory and in Postgres: 325 and 294 passed in the review.
- [x] The no-leak battery (ADR-071) passes unchanged. **Evidence:** `no_leak_test` and its world are not in the diff; passed.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: the order of notices and pointers, since a read of many does not keep it. Order by the ids asked for.
- What must not be touched: `prompts.json`.
- No external call moves inside a transaction.
- Migrations: no. Public API: no change. Rollback: revert.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: `../tejente-sql-reads`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-155 to SPRINT-164, from the branch `perf/sql-reads`
- CI: not run
- Review: sprint-reviewer, one pass: no blockers; four minor points, left as they are
- Merge (commit): none
- Notes / blockers: `--stale`: knowledge 3719, web 1519 and 1128 passed. In the large network `search` goes from 97 to 15 reads. Still read one by one, outside the four places: the causes of `get_claim`, the targets in the history of an entity, and the steps of a chain of merges (in `docs/PERFORMANCE.md`). An active pointer with no approved revision, which should not exist, would leave four linked pointers and not five. Not run: S3, CI
- Start: 2026-12-29T19:35:35+01:00
- Branch: perf/sql-reads
- End: 2026-12-29T20:10:45+01:00

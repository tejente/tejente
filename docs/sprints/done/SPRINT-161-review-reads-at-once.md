---
id: SPRINT-161
title: Review, counters and skills without a read per item
slug: review-reads-at-once
status: done
priority: 33
created_at: 2026-12-29
depends_on: [SPRINT-154, SPRINT-155, SPRINT-160]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [performance, review, web]
---

# SPRINT-161 — Review, counters and skills without a read per item

## Objetivo

The review queue, the counters of the menu and the list of skills cost the same with two items as with fifty.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `search/application/list_pending.ex`: reads the current text of each proposal even when only the count is asked for. The menu asks for it at every change of the network, for each open screen. It also walks the graph once for each item.
- `shared/application/review_queue.ex`: reads area by area and, for each item, skills and pointers. The gaps are already read at once (GA12).
- `skills/application/list.ex` and `panel.ex`: the versions of each skill, one by one.
- `search/application/explore.ex`: one read by area, a walk for each claim, and 30 days of usage with their vectors.
- `pending/sources/{pointer,gap,decision}`: the items of a tray, one by one.

## Alcance

### Dentro

- The count of `list_pending` reads no text and walks no graph.
- `list_pending` and `review_queue` read areas, texts, skills and pointers at once; the dependents of all the items come from one walk by level.
- The versions of several skills in one read, in the list, the panel and the tray source.
- `explore`: areas and questions at once, and usage without vectors when they are not used.
- The three tray sources read their items at once.
- Nobody sees more or less than today: same items, order, totals, cursors and texts.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- The other anchors of handoffs besides works. SPRINT-155 says whether they are worth a sprint.
- The screens themselves.

## Plan de implementación

Tests first in each step.

1. The count of the menu, which is asked for most.
2. `list_pending` and `review_queue`.
3. Skills.
4. `explore` and the tray sources.
5. Update the counts and take the marks off.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: if it does not fit in one round, `explore` is what is left out, and it is said in the pull request.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The count of the menu makes the same number of reads with 2 and with 12 proposals, and none of texts — count test. **Evidence:** `pending_count_queries_test` (PF29) and the table: 12/52 reads to 7/7, no texts and no graph, and equal to the total of the list for four people.
- [x] `list_pending`, `review_queue`, the list of skills, `explore` and the three tray sources do not grow between 2 and 12 items — the table of SPRINT-155. **Evidence:** the table: `list_pending`, `review_queue`, the list of skills, `likely_gaps`, `popular` and the round of the trays do not grow. **Exception:** `explore answerable` (8/9) and `for_me` (15/16) send one read more for each 6 questions, up to the limit of 12: a choice of the orchestrator after the review, so that no statement comes near the 15 s of a connection.
- [x] The answers are the same as before in a world with every kind of item — comparison with saved answers. **Evidence:** `review_reads_answers_test`, saved with the code of before; the test also fails if a section it should compare is empty.
- [x] The no-leak battery (ADR-071) passes unchanged. **Evidence:** `no_leak_test`, its world and `prompts.json` are not in the diff; passed.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: the number of dependents if a shared walk counts twice a claim reached from two items. It is counted for each item.
- What must not be touched: who decides each item.
- Migrations: no. Public API: no change. Rollback: revert.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: `../tejente-sql-reads`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-155 to SPRINT-164, from the branch `perf/sql-reads`
- CI: not run
- Review: sprint-reviewer: one blocker (the saved answers left the searches out of the 30-day window, so parts of `explore` were compared empty), fixed in round 1 of 2; the reviewer had already compared those parts on its own, and the orchestrator read the fixes and ran their tests
- Merge (commit): none
- Notes / blockers: In the large network, `explore answerable` 8.9 s and `for_me` 11.9 s (before, over 60 s), `review_queue` 5.7 s (before, failed). `explore likely_gaps` is slower, 1.9 to 2.7 s: it loads every active claim of the areas in one statement of 93 000 rows; counting them without loading needs a new read. `pending` still grows by the claims that handoffs are anchored on (no sprint). `--stale`: knowledge 3771, web 2626 passed; `onboarding_migration_test` timed out once and passed alone. Not run: S3, CI
- Start: 2026-12-29T21:55:49+01:00
- Branch: perf/sql-reads
- End: 2026-12-29T23:28:26+01:00

---
id: SPRINT-163
title: The other lists read only their page
slug: other-lists-in-database
status: running
priority: 31
created_at: 2026-12-29
depends_on: [SPRINT-161, SPRINT-162]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [performance, documents, work, lists]
---

# SPRINT-163 — The other lists read only their page

## Objetivo

The lists of documents, works, cases, pointers and entities stop loading whole what they do not show.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `documents/application/pending_documents.ex` loads every document for a counter that is read when a screen opens and by `whoami`.
- `documents/application/list_documents.ex`, and the `search` of works, cases, pointers and entities, load everything and then filter and cut.
- `shared/application/area_usage.ex` does the same to count, and `related_works` in `search.ex` to find a few.

SPRINT-162 leaves the way to do it: light rows, visibility in the domain, whole objects only for the page.

## Alcance

### Dentro

- The counter of documents waiting reads light rows.
- The five lists follow the way of SPRINT-162.
- `area_usage` counts in the database, and `related_works` asks only for what it shows.
- Nobody sees more or less than today: same items, order, totals, cursors and texts.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- Lists that SPRINT-155 shows do not weigh: they are named in the pull request and left.
- Moving visibility or accents to SQL.
- New filters.

## Plan de implementación

Tests first in each step.

1. The counter of documents.
2. Documents, with their orders and cursors (FD1 to FD3, CU37).
3. Works and cases.
4. Pointers, entities and `area_usage`.
5. Update the counts.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: the order above is that of how often each one is asked for, by reading. If it does not fit, the last ones are left out and it is said in the pull request.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] For each list, filter, order and visibility, the pages, totals and cursors are those of before — comparison tests.
- [ ] A page of 20 loads at most 20 whole objects, and the counter of documents none — count tests of the rows decoded.
- [ ] The filter of keywords of documents still finds title, file name, description and tags — the CU37 tests pass unchanged.
- [ ] The no-leak battery (ADR-071) passes unchanged.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: who sees a document depends on whom it is shared with and until when: the light row must carry it.
- What must not be touched: the rules of visibility.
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
- Start: 2026-12-30T00:03:31+01:00
- Branch: perf/sql-reads

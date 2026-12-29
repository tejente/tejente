---
id: SPRINT-159
title: A change recomputes only what it touches in the trays
slug: tray-next-change
status: running
priority: 34
created_at: 2026-12-29
depends_on: [SPRINT-154, SPRINT-155, SPRINT-158]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [performance, pending]
---

# SPRINT-159 — A change recomputes only what it touches in the trays

## Objetivo

A change in the network no longer makes every tray load all the claims of its areas to know when to look again.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `pending/application/apply_changes.ex` computes again the sources that follow the type of the change and then calls `Trays.due_at` over **all** the sources of the tray.
- For the source of expiring claims, that is `ReviewQueue.next_expiring`, which loads every active and suspect claim of the areas to keep one date. It happens for each tray.
- The sources of pointers, skills and works include the events of handoffs, so nearly any event reaches them.

Respect ADR-073: a tray equals a rebuild, its fingerprint and the hourly check.

## Alcance

### Dentro

- The next instant of each source is kept with the tray; a change recomputes only that of the sources it touched.
- The next claim to expire is asked for in order of date, in small pages, and visibility is checked in the domain until the first one that counts. The index `claims_expiry` exists.
- A tray made by the previous release, without those instants, computes them once.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- Which events each source follows.
- The items of the sources, read one by one: SPRINT-161.
- The queue of changes and the poll.

## Plan de implementación

Tests first in each step.

1. Tests comparing with the present calculation in a world with every source.
2. `next_expiring` in pages.
3. The instant by source, with its migration.
4. Update the counts of SPRINT-155.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: the instant is kept by source, in one nullable column of the tray.
- Settled while planning, not asked: a person reviews it, because a wrong instant would hide something pending until the hourly check.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The next instant is the same as that of a full rebuild after each type of event of the sources — test over all the types.
- [ ] `next_expiring` gives the same date with warnings of different length by claim, claims the actor does not see and claims already in warning — contract tests.
- [ ] With 12 and with 200 claims that expire later, applying a change reads the same number of claims — count test.
- [ ] A tray without instants by source gives the right date and is filled — test.
- [ ] `pending_verify` finds no difference after a mix of changes — test.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: the warning depends on the length of validity of each claim, so the first to expire is not always the first to warn. The page must go on until no later claim can warn earlier.
- What must not be touched: the fingerprint and `verify`.
- Migrations: yes, one nullable column, only expand. Public API: no change.
- Rollback: the previous release ignores the column but would leave it old: a tray written by it must be told apart (by date or version) and computed again.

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
- Start: 2026-12-29T21:09:25+01:00
- Branch: perf/sql-reads

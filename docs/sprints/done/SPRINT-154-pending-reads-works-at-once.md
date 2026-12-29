---
id: SPRINT-154
title: The pending tray reads the works of its handoffs at once
slug: pending-reads-works-at-once
status: done
priority: 45
created_at: 2026-12-29
depends_on: [SPRINT-144]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [pending, handoffs, performance]
---

# SPRINT-154 — The pending tray reads the works of its handoffs at once

## Objetivo

Asking what is pending costs the same number of queries with two handoffs about works as with fifty.

## Contexto

Noted while reviewing SPRINT-138 to 147 and older than them. Read in the code at `ca904b1`; the time it costs was not measured.

- `pending/application/sources/handoff.ex`: `assigned_work/3` calls `d.work.get` once for each handoff about a work, `Support.anchor_area/3` reads the same work again, and `next_change/2` does both and reads them once more in `lease_end/3`.
- `handoffs/application/inbox.ex` presents every handoff of the member, reading each anchor, also when `whoami` only wants the count (HO8).
- `d.work.get_many/2` exists already and `Waiting.waiting_ids/2` reads at once.

Respect HO4, HO8, WK21, WK34 and ADR-072.

## Alcance

### Dentro

- The works of the handoffs are read in one query for each call of `items`, `next_change` and `inbox`, and used for the assignment, the anchor and the end of the lease.
- The count of `whoami` reads no anchor, since it does not show them.
- Nobody sees more or less than today: same items, order, counts and dates.

### Fuera

- The other anchors (claims, documents, gaps, skills, areas, access requests), which are still read one by one.
- Caches, indexes and the design of the trays.

## Plan de implementación

Tests first in each step.

1. Test that counts the reads of works with 2 and with 20 handoffs, seen red.
2. The source of `pending`; then `inbox` and the count.
3. The same answers compared on a world with every kind of anchor.

## Decisiones ya tomadas

- Settled while planning, not asked: only works, which are the anchor the network itself sends most (assignments and notices). If the others weigh too, it is another sprint with a measure in hand.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With 2 and with 20 handoffs about works, `pending`, the calculation of the next change and `inbox` make the same number of reads of works — tests with a store that counts. — `pending_work_reads_test.exs` and `postgres/pending_work_queries_test.exs` pass; on the old code they fail (6 reads against 60 for `pending`).
- [x] The count of `whoami` makes no read of anchors — test. — test with the anchor stores taken away, red on the old code.
- [x] A handoff whose work was deleted, is hidden, is taken by another key or waits for others gives the same as before — the existing tests pass without changes, and one new test for each case that has none. — no existing test changed; the reviewer compared old and new on 250 random worlds, identical.
- [x] The no-leak battery passes unchanged. — `mcp/no_leak_test.exs`, not touched by this sprint.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.


## Riesgos y límites

- What could break: a work that changes between the two reads of today; now both see the same one.
- What must not be touched: the rules of who may take a work.
- Migrations: no. Public API: no change.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-29T03:28:39+01:00
- Branch: fix/decide-and-pending (chain SPRINT-152 to 154)
- Worktree: ../tejente-decide-and-pending
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-152 to 154, `fix/decide-and-pending` to `dev`
- CI: not run
- Review: independent, over this sprint and the chain, no blockers. One fault of SPRINT-152 fixed after it: Decidir
  offered to uphold a duplicate of an archived claim, which always failed; now it is only dismissed (DI9).
- Merge (commit): none
- End: 2026-12-29
- Notes / blockers: not run: S3, `outbox_e2e`, `scripts/verify.sh` as a whole. The other anchors are still read one by
  one. The count of `whoami` includes handoffs with a hidden anchor, which `pending` leaves out: as before, not touched.
- End: 2026-12-29T03:56:08+01:00

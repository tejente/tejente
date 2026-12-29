---
id: SPRINT-152
title: A dispute can be closed when one of its claims is archived
slug: close-dispute-of-archived-claim
status: running
priority: 60
created_at: 2026-12-29
depends_on: [SPRINT-141, SPRINT-146]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [claims, disputes]
---

# SPRINT-152 — A dispute can be closed when one of its claims is archived

## Objetivo

Whoever decides in an area can always close a dispute, also when one of its claims was archived or merged meanwhile, and the other claim gets out of `disputed`.

## Contexto

Found while running SPRINT-146 and older than it. Reproduced on 2026-12-29 at `ca904b1` (branch of SPRINT-138 to 147) with a throwaway test in memory:

- Archiving or merging a claim with an open `doubtful` or `contradiction` dispute is allowed and leaves the dispute open.
- From then on both answers, approve and archive, fail with `invalid_transition` ("Cannot resolve dispute claim … in state archived"), whichever side was archived. The dispute stays in the queue for ever and the other claim of a contradiction stays `disputed`.
- Cause: `resolve/6` and `restore/5` of `claims/application/decide.ex` ask `Claim.resolve_dispute/2` and `Claim.archive/2` for both sides, whatever their state.
- Read, not reproduced: a merge moves the links to the survivor, so the walk from the merged claim no longer reaches the dependents that hold the cause of its dispute.

Respect DI6, DI7, DI8, DE19, DE21 to DE33 (ADR-135) and CH19 (ADR-138).

## Alcance

### Dentro

- Dismissing (approve) closes the dispute. A side that is archived or merged stays so; the other returns to the state it had, with DI6 as today.
- Upholding (archive) closes the dispute. If the disputed claim was already archived it is not archived again: no second `ClaimArchived` and no new cause. If the archived one is the other side, the disputed claim is archived as today and nothing is restored.
- Both sides archived: the dispute closes and no claim changes.
- The causes of the dispute are removed from every dependent, also from those that a merge moved to the survivor. Causes of another origin stay.
- After a dispute is upheld against a claim that was already archived, `undo` of that archive is refused, as for one archived by upholding (DE27).
- The simulation (`dryRun`) says the same as the decision (DE10, DE11), and the effects name only what changed and the decider sees (DE19).
- Disputes already stuck are closed by deciding them: no migration and no repair job.
- `docs/SPEC.md` (next free DI ids, DI6, DI7 and DE27 amended), its index and the next free ADR.

### Fuera

- Closing the dispute by itself when a claim is archived or merged.
- Refusing to archive a claim in dispute.
- Duplicate disputes, whose rules do not change.
- Claims deleted with an entity.

## Plan de implementación

Tests first in each step.

1. Use case tests of the eight cases (dismiss and uphold; disputed claim archived, other archived, both archived, merged), seen red.
2. `resolve` and `restore` take each side in the state it is in, read inside the lock.
3. Causes of dependents moved by a merge, with their areas locked.
4. `undo` after an upheld dispute; then the same cases on Postgres and in the simulation.
5. `catch_up`, history and Actividad over these events; docs.

## Decisiones ya tomadas

- Settled while planning, not asked: archiving keeps leaving the dispute open, because undoing an archive relies on it (DE21) and somebody still has to say who was right. Only closing it changes. It is the narrowest option and can be reversed.
- Settled while planning, not asked: an archive confirmed by an upheld dispute is not undone, as DE27 already says of the others.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Each of the eight cases closes the dispute and leaves both claims in the state of the scope — use case tests.
- [ ] No dependent keeps a cause of a closed dispute, also after a merge into a claim of another area, and it keeps the other causes — use case and Postgres tests.
- [ ] Upholding against a claim already archived writes no `ClaimArchived`, and its `undo` answers `undo_not_possible` — test.
- [ ] Archive, undo the archive, then close the dispute: it ends as today — test.
- [ ] `dryRun` and decision give the same effects in the eight cases — test.
- [ ] A dispute left stuck by the code of before is closed by this one — test over stored data.
- [ ] The existing tests of disputes, undo and `catch_up` pass without changes, but for texts of the amended ids.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.


## Riesgos y límites

- What could break: the order in which events are written, which `catch_up` reads (CH19).
- What must not be touched: who may resolve a dispute (DI8) and escalation.
- Migrations: no. The tool keeps its arguments and answers.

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
- Start: 2026-12-29T02:00:59+01:00
- Branch: fix/decide-and-pending

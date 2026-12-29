---
id: SPRINT-153
title: Approving takes every lock it needs, and a merge says nothing of a hidden area
slug: decide-locks-and-hidden-merge
status: running
priority: 58
created_at: 2026-12-29
depends_on: [SPRINT-140]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [claims, locks, visibility]
---

# SPRINT-153 — Approving takes every lock it needs, and a merge says nothing of a hidden area

## Objetivo

Approving a claim linked with others of its import works at the first try, and merging into a claim the decider cannot see answers as if it did not exist.

## Contexto

Two faults noted in SPRINT-140 and older than it, both reproduced on 2026-12-29 at `ca904b1` (branch of SPRINT-138 to 147) with a throwaway test in memory.

**Approval that always fails.** Claims `r1` (already active) and `r2` (proposed) come from one import and `r1` uses `r2`; `r2` has a pending link to a claim in doubt, and a claim of another area depends on `r1`. Approving `r2` answers `internal_error`, "Cascade scope changed while locking; retry", on every try. Cause: `Decide.claim_action(:approve)` gives `Cascade.with_lock` a root only for a change, while `Publish.import_links/5` passes the doubt on to `r1` and what depends on it. The retry walks the same roots, so it never gets the missing area. Read, not reproduced: if `r1` was moved to another area, it is saved without the lock of that area.

**Hidden area.** `decide merge` with `mergeInto` a claim of an area the decider does not see answers `forbidden`, "… cannot merge in area regulations"; one that does not exist answers `not_found`. So the answer tells that the claim exists and names its area. `refuse_hidden!/4` only looks at the id decided, not at the survivor.

Respect ADR-005, ADR-017, ADR-025, ADR-071, IN16 and DE19.

## Alcance

### Dentro

- The approval locks the areas of the claims whose links it will create and of what depends on them. The set is read again on each try, since another end of the import may be published meanwhile.
- Every other caller of `Publish.publish_candidate` is checked for the same fault, and corrected if it has it.
- `mergeInto` follows the rule of the id decided: hidden for who neither sees it, nor decides in its area, nor is named by it. Then the answer is the one of a claim that does not exist, same code and same text.
- Who sees the claim but may not merge there still gets `forbidden`.
- The same in the simulation.
- `decide merge` into a hidden claim enters `calls/1` of `no_leak_world.ex`.
- `docs/SPEC.md` (IN16 and the next free DE and ME ids) and its index.

### Fuera

- Changing how many times the locks are tried or the order in which they are taken.
- The code of the error when the tries run out for a real race.
- Who may merge.

## Plan de implementación

Tests first in each step.

1. Test of the approval in memory, seen red; roots and areas of the links; then the same on Postgres.
2. Test of the hidden merge, seen red; the check of the survivor before anything else is said of it.
3. No-leak battery, simulation and docs.

## Decisiones ya tomadas

- Settled while planning, not asked: the hidden survivor answers `not_found`, as every hidden target already does (ADR-025).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The approval described above is `ok` at the first try, and `r1` and its dependent end suspect with the cause — use case and Postgres tests.
- [ ] The same with `r1` moved to another area, whose lock is held when it is saved — test.
- [ ] Two approvals of the same import at once, one for each end, both end `ok` with the link created once — Postgres test.
- [ ] Merging into a hidden claim and into one that does not exist give answers that differ only in the id sent, deciding and simulating — tool test.
- [ ] Who sees the survivor and may not merge there gets `forbidden` — test.
- [ ] The no-leak battery passes with the new call.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.


## Riesgos y límites

- What could break: an approval holds more areas for a moment; those with no links of this kind must hold the same as today.
- What must not be touched: the matrix of permissions and the checks of each link (L7).
- Migrations: no. Public API: a `forbidden` becomes `not_found` for who does not see the claim.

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
- Start: 2026-12-29T02:39:31+01:00
- Branch: fix/decide-and-pending

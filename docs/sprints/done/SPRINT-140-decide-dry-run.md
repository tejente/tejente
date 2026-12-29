---
id: SPRINT-140
title: "See what a decision would do before taking it: decide with dryRun"
slug: decide-dry-run
status: done
priority: 46
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [decide, claims, mcp, web, no-leak]
---

# SPRINT-140 — See what a decision would do before taking it: decide with dryRun

## Objetivo

An agent tells its person what a decision would do before taking it: "If you archive this rule, 6 claims of Ventas and 2 of Obra become suspect. Shall I go on?". The decision itself then says the same, and neither tells anything about what the decider cannot see.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_a4774bf8-ceb0-464f-83bd-34f8106cc98e`, planning work `work_0fd636f4-033b-4cc4-b395-275b22a1edee`. Code read at `dev` 60df3c9, not run; `decide`, the cascade and the publication are the same at a05a902.

- **Leak today**: archiving a claim, upholding or dismissing a dispute and renewing return in `effects` the id of every claim they reach, also those the decider cannot see (`Claims.Application.Decide`). `refuse_cycle` already hides such names.
- **Approving says little**: `Publish.publish_change` drops the result of `mark_dependents_suspect`, and `resolve_linked_gaps` returns `:ok`. The answer is only "active (vN)". A merge does not say how many links moved.
- **The preview of the web counts something else**: `ClaimLive` `simulate` uses `Graph.Application.Impact` (all link types, depth 10, any state). The cascade follows `depends_on` and `uses` to `max_cascade_depth` (20). It also says how many claims the reader cannot see (WB13), against NL7.
- `EctoUnitOfWork` rolls back on any exception, and the in-memory adapter restores its snapshot. Events and notices go to the outbox in the same transaction.
- `propose` and `entity create` already take `dryRun`.

Traps:

- `dropLinks` is written by `decide_for` in `mcp/tools.ex`, in transactions of its own, before `Decide.run`.
- `decide` first looks for the stored answer of its `requestId`.
- `decide_item` turns any exception into an `error`: the signal that undoes a simulation must not end there.
- `publish_move` calls `carry_questions`, which writes with `d.scope` instead of `tx`: check that it is undone too.

Previous decisions to respect: ADR-005 (locks of a cascade), ADR-009 (no external call while holding locks), ADR-025 and ADR-071 (no leak), DQ4 (batches), DE9 (`requestId`).

## Alcance

### Dentro

- **`decide` takes `dryRun`** for claims, disputes and gaps, with every action they admit. It runs the real decision in its transaction, with the same checks, permissions and locks, and undoes it. Nothing is written, notified or emitted. The answer says that it was a simulation.
- **`requestId`** stays required. A simulation neither reads nor stores the answer of one, so the same id decides afterwards.
- **Other types** (skill versions, pointers and their changes, workflow versions, access requests) answer `invalid_input`: they cannot be simulated. The type is told by the form of the id, before looking for it, so the answer is the same when it does not exist.
- **Several ids** follow the limits of a real decision. Each one is simulated alone on the present state, and the description of the tool says so.
- **No reason** in a simulated reject or archive does not stop it: the item says that deciding will need one.
- **`dryRun` with `dropLinks`** is refused before writing anything.
- **Effects of the real decision and of the simulation**, built once:
  - approving a change: the claims that become suspect;
  - approving what answers a gap: the gap closed and how many people who asked are told;
  - merging: how many links move;
  - for the claims reached: how many in each area, besides their ids.
- **What the decider does not see** is neither named nor counted, in the simulation and in the real decision: claims reached, the other claim of a contradiction, gaps, and links whose other end is hidden. The effects on them still happen.
- **A fixed notice** says that there may be other claims affected that the decider cannot see. It is the same whether there are or not.
- **The web preview of archiving** uses the simulation and drops "N more that you cannot see". It gives the claims and areas that archiving would report.
- Texts in English and Spanish; schema, description and `help` of `decide`; `calls/1` of the no-leak battery. `docs/SPEC.md` (the next free DE ids; WB13 amended) and its index; the next free ADR for simulating by undoing the real decision.

### Fuera

- Simulating skill versions, pointers, workflow versions and access requests.
- Simulating a batch as a sequence, where one item changes the next.
- Holding the result between simulating and deciding.
- New buttons in the web to simulate other actions.
- Undoing a decision already taken (`work_d2eb9d66-fa54-4149-a449-5061e8f21051`).

## Plan de implementación

Tests first in each step.

1. The effects of the real decision: only what the decider sees, the counts by area and the notice.
2. The new effects: change, gap and merge.
3. The simulation in the use case: undo, `requestId`, reason and types not admitted.
4. The field in the tool, the refusal of `dropLinks`, the description and the help.
5. The web preview. Remove `Impact` and what only it used, once nothing calls it.
6. The no-leak calls and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the recommendations: claims, disputes and gaps only; what is hidden is neither named nor counted, also in the real decision, with a fixed notice; the real decision explains its effects too; the reason is not needed to simulate; simulating an approval calls the embedder; `dryRun` with `dropLinks` is refused; the web uses the same calculation; the pull request waits for review.
- Settled while planning, not asked:
  - The present sentences of `effects` keep their form for what the decider sees; the counts by area go in a field of their own.
  - Simulating needs the same permission as deciding.
  - A claim already suspect for the same cause is not told again, as the cascade does today.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] After a simulation of each action, claims, links, gaps, disputes, indexes, cached questions, guides, outbox and stored answers are as before — use case tests, and one against Postgres.
- [x] On the same state, the simulation and the decision give the same effects, for each action on claims, disputes and gaps — tests that simulate, decide and compare.
- [x] The `requestId` of a simulation decides afterwards; one already used to decide still simulates on the present state — tests.
- [x] A decider who does not see a claim, gap or link reached gets no id and no count of it, in the simulation and in the decision, and the notice is the same as without it; the hidden claim does become suspect when deciding — tests and the no-leak battery.
- [x] Approving a change names what becomes suspect; approving the answer of a gap names it and how many are told; merging says how many links move — use case tests.
- [x] The counts by area add up to the claims named — test.
- [x] Rejecting and archiving without a reason simulate and say that one is needed; deciding without it is still refused — tests.
- [x] Each type not admitted is refused with the same answer whether it exists or not, and nothing is written — MCP tests.
- [x] `dryRun` with `dropLinks` is refused and the suggested links stay — MCP test.
- [x] A batch that would be refused is refused in the simulation too — test.
- [x] Who may not decide gets the same error simulating as deciding — tests.
- [x] When the embedder fails, simulating an approval fails as deciding would — test.
- [x] The preview of the claim page gives the figures of archiving, says nothing of hidden claims and changes nothing, in `en` and `es` — LiveView test.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: whoever reads the `effects` of a decision and expected ids of areas it cannot see.
- What must not be touched: who may decide, what a decision does, and the order of its locks.
- A simulation holds the locks of the areas it reaches while it runs, as deciding does. The web preview, today a read, takes them too: on a claim with very many dependents it is slower than now.
- Simulating an approval has the cost of one embedding.
- Something may change between simulating and deciding.
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer, two blockers (a merge locked rows of areas it does not hold; a benchmark script called removed code), fixed in 2756554 and afb0c0a and read by the orchestrator
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole, the map benchmark. Faults that predate the sprint, not fixed: approving a new claim with a pending link to a claim that is not clean and a dependent in another area fails on every retry (scope changed while locking); merging into a claim of an area the decider cannot see answers forbidden naming the area. Pending before the merge: Ricardo reviews the effects texts and the preview of the claim page.
- Start: 2026-12-28T12:21:52+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T13:13:17+01:00

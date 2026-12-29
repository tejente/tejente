---
id: SPRINT-141
title: Undo an archive or a rejection taken by mistake
slug: undo-archive-or-reject
status: done
priority: 45
created_at: 2026-12-28
depends_on: [SPRINT-140]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [decide, claims, mcp, web, no-leak]
---

# SPRINT-141 — Undo an archive or a rejection taken by mistake

## Objetivo

Who archived or rejected the wrong claim puts it back within 7 days, with `decide` or from its page. It keeps its id, text and links, and what became suspect only because of it recovers.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_80bf73a0-905d-43c2-9d7d-ac3147f43461`, planning work `work_d2eb9d66-fa54-4149-a449-5061e8f21051`. Code read at `dev` 60df3c9, not run; `decide`, the cascade and the publication are the same at a05a902.

- **No way back**: `Claim` has no transition out of `archived` or `rejected`. Today the claim is proposed again, with another id and without its links.
- **The state before is not in the event**: `ClaimArchived` carries only the reason (and the dispute, when it upholds one). `archive` changes only `state` and `merged_into`, so causes and validity stay in the claim.
- `ClaimArchived` is emitted for a plain archive and for an upheld dispute; a merge emits `ClaimsMerged` and an absorbed change stays archived with `merged_into`.
- **An archived claim holds no suspicion** (`@can_hold_suspicion`): a change upstream while it is archived marks what is below it, not the claim itself. `Cascade.causes_of` gives the causes of a claim that is suspect, expired or disputed, but not that a direct one changed or was archived.
- Dependents carry the cause `{root: claim, origin: :archive}`. `Cascade.clear_dependents` removes one cause and keeps the rest, and it tells subscribers, not owners.
- Archiving removes the vector and the lexical entry, with the phrasings; `IndexAliases` writes them again later for an active claim.
- **Rejecting** reopens the gaps of the proposal (`GapReopened` with `rejected: <claim>`), tells the author and, when the claim was not written by hand, adds a `:rejected` example to the guide of the area, which goes to the extraction prompt. `AreaGuideStore` cannot remove one.
- Lists of event types to extend: `Shared.Application.Routing`, `Pending` sources (decision, handoff, expiring, gap), `History`, `ListActivity` and `TejenteWeb.ClaimHistory`.

Previous decisions to respect: ADR-005 (locks of a cascade), ADR-009 (no external call while holding locks), ADR-011 (history is never rewritten), ADR-071 (no leak), DE5 and DE9, and the simulation of SPRINT-140.

## Alcance

### Dentro

- **`decide` takes the action `undo`**, with `ids` and a required `reason`. For each claim it undoes its last decision, if it was an archive or a rejection of at most 7 days ago. Several ids are allowed, each with its own result.
- **Who**: whoever may take that same decision (`archive` or `reject`) in the area now, whoever took it. A delegation that covers it is enough; no new one is needed.
- **Undoing an archive**:
  - the claim goes back to the state it had, recomputed from its causes, and is found again by `search`;
  - its archive cause is removed from its dependents, and any other cause stays;
  - what changed meanwhile in the claims it depends on (`depends_on`, `uses`) makes it suspect, with the same causes the cascade would have given it;
  - a dispute open when it was archived leaves it disputed only if it is still open.
- **Undoing a rejection**:
  - the proposal is `proposed` again and waits for its owner;
  - each gap it answered goes back to it if still open and without another proposal; if not, the proposal returns without it and the answer says so;
  - the example it left in the guide of the area is removed.
- **Refused, with the reason and nothing written**: a claim whose last decision is another one, merged, absorbed or archived by upholding a dispute; more than 7 days; decided before this sprint, as its previous state is unknown; or any case where returning would overwrite a later decision.
- **The record**: `ClaimArchived` carries the previous state. New events for the undone archive and the undone rejection, with the reason and the event they undo. The history, Activity and the claim page show both.
- **Rectification**: whoever got a notice of the decision and still sees the claim gets one that it was undone: subscribers, owners of the dependents and the author of the proposal.
- **`dryRun`** works with `undo`, with the rules of SPRINT-140 on what the decider does not see.
- **The claim page** has an "Undo" button with a reason, for who may use it and while the time lasts.
- Texts in English and Spanish; schema, description and `help` of `decide`; `calls/1` of the no-leak battery. `docs/SPEC.md` (the next free DE and WB ids), its index, `docs/CONTEXT_MAP.md`; the next free ADR.

### Fuera

- Undoing merges, approvals, renewals, disputes, closed gaps, skill versions, pointers, workflow versions and access requests.
- Undoing an undo: the claim is archived or rejected again.
- Undoing a whole batch by its `requestId`.
- Recovering what was archived before this sprint.
- An undo button on the Decide screen.

## Plan de implementación

Tests first in each step.

1. The transitions of the claim and the previous state in `ClaimArchived`.
2. Undoing an archive: index, dependents and causes that came meanwhile.
3. Undoing a rejection: gaps and example.
4. Permission, time and refusals; the simulation.
5. Events, rectifications and the lists of event types.
6. The tool, the help, the claim page, the no-leak calls and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the seven recommendations: only archives and rejections; 7 days; whoever may take that decision now; what changed meanwhile makes it suspect, a gap already answered does not stop it, and it is refused only when it would overwrite another decision; a rectification to whoever was told; several at once, each with its result; also in the web, on the claim page. It goes after SPRINT-140 and waits for review.
- Settled while planning, not asked:
  - The 7 days count from the event of the decision and are not configurable.
  - A claim whose validity ended meanwhile returns, and the expiry job expires it as any other.
  - The embedding is asked before the transaction. With the AI of the network stopped, undoing an archive is refused with that reason; undoing a rejection needs no AI.
  - A claim alike published meanwhile does not stop it.
  - When what changed meanwhile is in an area the decider does not see, the claim is suspect and the answer names nothing of it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] An archived claim returns with the same id, version, text, links and validity, to each state it could have had, and `search` finds it — use case tests, and one against Postgres.
- [x] Its dependents recover when the archive was their only cause, and stay suspect with another one — test.
- [x] A claim it depends on that changed, was archived, expired or was disputed meanwhile leaves it suspect with that cause; one that did not change leaves it clean — tests.
- [x] A rejected proposal is again in the queue of its owner, can be approved, and its example no longer reaches the extraction prompt; the other examples stay — tests.
- [x] Its gap returns to it if free; with another proposal or answer it is not touched and the answer says so — tests.
- [x] Each refusal of the scope gives its reason and writes nothing — tests, with the limit of 7 days just before and just after.
- [x] Who may archive undoes the archive of another person; who may not, or lost the permission, gets the error of deciding; who does not see the claim gets `not_found` — tests.
- [x] In a batch, one refused does not stop the others — test.
- [x] Two undos at once write one — test.
- [x] The history keeps the decision and shows the undo with who, when and why, in `en` and `es` — tests.
- [x] Subscribers, owners of dependents and the author get one rectification each; who no longer sees the claim gets none — test.
- [x] The simulation of an undo gives the effects of undoing and writes nothing — test.
- [x] Neither the answer nor the notices tell anything of a hidden claim or gap — tests and the no-leak battery.
- [x] The claim page shows the button only to who may undo and while it lasts, in `en` and `es` — LiveView test; Ricardo looks at the screen.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: during a deploy, an old server reads events of a type it does not know. Check that history and the pending trays skip them.
- What must not be touched: what archiving and rejecting do today, and the past entries of the history.
- Undoing an archive costs one embedding, and the phrasings come back on a later tick.
- An agent may have used the claim, or its absence, before the undo: only who was told is told again.
- Migrations: only if removing the example of a rejection needs to know its claim; expand only.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer in three passes: two blockers (a claim that came back clean when it should be suspect; an undo that crashed after an entity deletion), fixed in 1e35051 and 1490948 and checked again by the reviewer against a claim never archived
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, outbox_e2e of the other apps, CI, scripts/verify.sh as a whole. Known limits in ADR-135: what came through a claim deleted since is not seen by an undo; during a rolling deploy an old node may leave a returned proposal out of a stored tray until its next change. Pending before the merge: Ricardo looks at the claim page.
- Start: 2026-12-28T13:13:18+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T14:22:52+01:00

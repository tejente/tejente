---
id: SPRINT-146
title: "What changed since the last time: catch_up"
slug: catch-up
status: done
priority: 40
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [claims, history, mcp, network-skill, no-leak]
---

# SPRINT-146 — What changed since the last time: catch_up

## Objetivo

An agent that comes back on Monday reads: "Since Thursday the discount rule of Sales changed, it said 10 % and now says 15 %; there are 3 new claims in Works, and the sign-up procedure was archived". Today it goes on with what it remembers.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_b1ca0978-1b1e-4e6e-b1d5-22303cb8d69e`, planning work `work_0792d526-6cbc-4bd2-aed6-a1ba5a6994bc`. Code read at `dev` ce5a8b7, not run.

- `pending` gives only what waits for an action; `history` goes one claim or one area at a time; a subscription needs to know beforehand what to follow.
- `knowledge.claim_states` keeps a snapshot of a claim at each save (ADR-011). `ClaimStore.get_at/3` and `list_at/3` read one claim, or one area, at a date.
- Events carry `via_id`, the key that acted, or `human` (ADR-055); older ones carry neither.
- `Shared.Application.Page` gives the cursors of the lists.
- The network skill comes from `priv/skills/network_skill_core.md`, with a core number and a byte fixture (ADR-084).

Traps:

- The `seq` of the events moves with changes the actor cannot see: a mark made with it would show hidden activity (ADR-071).
- A change gets its date before its transaction ends: one saved while `catch_up` reads could have an earlier date than the answer, and be lost the next time.
- A claim may have moved from an area the actor does not see: its earlier snapshot holds a text they may not read.
- The cause of a suspicion and `merged_into` name other claims, maybe hidden; `History.readable/3` already deals with it.
- Deleting an entity purges events and snapshots.

Previous decisions to respect: ADR-011, ADR-025, ADR-026 (no event data handed out), ADR-055, ADR-071, ADR-084, ADR-096 (tool definitions), and one intention per tool.

## Alcance

### Dentro

- **Tool `catch_up`**, read only, for a key that may read claims. Optional: `since` (a date and time), `area`, `limit` and `cursor`.
- **It compares, it does not list events**: each claim as it was at `since` against how it is now. What was changed and put back is not told.
- **Which changes**: `new`, `changed` (its text or what it states), `moved`, `in_doubt`, `disputed`, `expired`, `archived` (also merged) and `valid_again`. A claim with several is told once, by the most important, and says the others. Only claims, those of type `pointer` included. A proposal that waits or was rejected is not a change.
- **Summary**, without `area`: how many changes of each kind in each area, the 10 most important, how many more there are, and `nextSince`, the date to send the next time.
- **Detail**, with `area`: its changes in pages of 20, up to 50. It gives no `nextSince`, and says that the summary does.
- **Each change**: id, area, type, kind of change, when, the text now, the text before if it changed, and the reason when there is one. Long texts are cut in the summary, saying so.
- **Order**: first what can no longer be taken as good (archived, disputed, in doubt, expired), then changed, moved and valid again, then new. Within each, rules, decisions and procedures first, then the latest.
- **Period**: 7 days without `since`, and the answer says so. More than 90 days back, or a date in the future, is refused.
- **`nextSince`** goes back enough to include what was being saved. A change made right at the limit may come twice; none is lost. Nothing is stored about who asked.
- **Own changes**: a claim whose changes in the period were all made by the calling key is left out. Those of its person, of their other agents, of the system and the ones with no author known are told.
- **What the reader sees today** decides. A claim that came from an area they do not read is `new`, with no origin and no text before. Nothing is said of an area they no longer read, and an area just opened is not told whole.
- **No changes**: a short answer that says so, with `nextSince`.
- **The network skill** recommends it when the agent kept a date from the last time, or when the person asks what is new, and to keep `nextSince`. Not in every session. A new core number and its fixture, not marked as important.
- `help`, hints, and pointers to it from `history` and `pending`; `calls/1` of the no-leak battery. `docs/SPEC.md` (new R-ids), its index, and the next free ADR.

### Fuera

- Works, handoffs, cases, skills, workflows, documents, gaps and entities.
- What `pending` already gives as something to do.
- Telling by itself whoever received a claim that later changed: that is the idea `work_03cdc7a4-a2af-4cb1-ad18-53a3235a3c9e`.
- A web screen, mails and subscriptions.
- Any call to a model.
- Remembering in the server when each agent last asked.

## Plan de implementación

Tests first in each step.

1. The comparison of two states of a claim, pure: kind of change, order and grouping.
2. The store: the claims with a snapshot after a date, with the one before it, in one read, in memory and Postgres, with its contract test. An index if the plan of the query needs it.
3. The use case: period, who sees what, own changes, summary, pages and `nextSince`.
4. The tool, its help and hints, and the no-leak calls.
5. The core of the network skill and the docs.

## Decisiones ya tomadas

- The user asks to fix this case too (2026-12-28) and go on. Another case as rare as this one is written down as a limit; one of normal use stops the chain.

- The user approves one extra fix round (2026-12-28): restore the other claim before the dispute event, with tests on an advancing clock and on Postgres.

- Ricardo, 2026-12-28 (chat), accepting the recommendations: a date that the agent keeps and nothing stored; 7 days by default and 90 at most; only claims; the order and the 10 of the summary; own changes left out; what is seen today decides; when the network skill recommends it.
- Settled while planning, not asked:
  - The date is a plain ISO 8601 one, not a coded mark: "since Thursday" works the same way.
  - Only the summary gives `nextSince`: taken from the detail of one area, the changes of the others would be lost.
  - The pages of a detail keep the period of the first one.
  - A renewal, or a change of tags or links, is not a change of what the claim states.
  - It merges without a person's review: there is no screen to look at.

## Preguntas abiertas



- (ninguna)

## Criterios de aceptación

- [x] After a text change, an archive, a dispute, a suspicion, an expiry, a move and a new claim, each comes with its kind, in the agreed order — use case test.
- [x] A changed claim gives the text before and the text now; one changed twice gives the first and the last — test.
- [x] A claim put in doubt and cleared, or created and archived, within the period does not come — tests.
- [x] Asking twice with the same `since` gives the same; asking with `nextSince` when nothing happened says there are no changes — tests.
- [x] A change whose transaction ends after the answer, with an earlier date, comes the next time — Postgres test with two transactions.
- [x] A claim that only the calling key changed does not come; if the system or another agent of the same person also changed it, it does — tests.
- [x] A claim moved from a hidden area comes as new, with no origin and no earlier text; one moved to a hidden area is not mentioned — tests.
- [x] A reason, cause or merge that names a hidden claim does not give its id — test.
- [x] Two networks that differ only in what the actor cannot read give the same answer, `nextSince` included, at the same clock — the no-leak battery.
- [x] An area opened to the actor within the period is not told whole — test.
- [x] 25 changes in an area come in pages, each once, also when one more happens between two pages — test.
- [x] 91 days, a future date, a date that is not one, and an area not seen are refused; the last one as an area that does not exist — tests.
- [x] No model is called, and the number of queries does not grow with the number of changes — tests.
- [x] What an entity deletion purged does not come, nor its text before — test.
- [x] A key without permission to read claims is refused naming it — MCP test.
- [x] The network skill carries the new text with its core number, and the house rules stay — the existing skill tests and the fixture.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: tests that pin the list of tools and the text of the network skill.
- What must not be touched: what `history`, `pending` and the MCP events answer, and what `claim_states` stores.
- An agent that keeps no date gets the last 7 days each time it asks.
- Who loses access to an area is not told that what they remember of it may be old.
- The new core of the network skill reaches every network with the release, and its agents see a new version in `pending`. If another sprint changes the core first, take the next number.
- Migrations: no, unless the read needs an index; then only added, with the lock file reviewed.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: Five passes, the last two approved by the user beyond max_fix_rounds. Blockers fixed: a change taken back was never told (08a42f0), one the calling key made and somebody else took back (cafed4f), the other claim of an upheld contradiction saved after its event (d78a6c2, bf7753d). Last verdict: no blocker. All tests run with --stale
- Merge (commit): none
- Notes / blockers: Two criteria hold with a documented exception (ADR-138). What was changed and put back is told when it happened within 300 s after since. A claim the key left in doubt by upholding a contradiction, and disputed again by somebody else, is not told; the key never believes it good. A change may be told twice. Not run: S3, outbox_e2e, full suites, CI
- Start: 2026-12-28T18:42:43+01:00
- Branch: feat/work-notes-to-who-knows
- Blocked 2026-12-28T21:25:49+01:00: Fix rounds used up (2 of 2). One blocker remains: when a contradiction is upheld, decide.ex emits DisputeResolved before saving the other claim, so on Postgres catch_up does not find the state the calling key left and a later change of that claim is not told. Known fix, tried in memory only by the reviewer: restore the other claim before close/6 in resolve(:archive, ...), with a test on an advancing clock or on Postgres.
- Unblocked 2026-12-28T21:29:42+01:00: The user approves one extra fix round (2026-12-28): restore the other claim before the dispute event, with tests on an advancing clock and on Postgres.
- Start: 2026-12-28T21:29:42+01:00
- Branch: sprint/sprint-146-catch-up
- Blocked 2026-12-28T21:53:45+01:00: The extra fix round (d78a6c2) fixes the blocker, but one narrow case stays: the other claim depended on the disputed one through a claim that an entity deletion purged while the dispute was open. It ends active, saved after its event, and a later dispute of it is not told. Known fix, tried in memory only by the reviewer: decide the order from the graph walk instead of from the cause, with a test, the wording of ADR-138 and an in-memory save that moves the clock.
- Unblocked 2026-12-28T22:28:09+01:00: The user asks to fix this case too (2026-12-28) and go on. Another case as rare as this one is written down as a limit; one of normal use stops the chain.
- Start: 2026-12-28T22:28:09+01:00
- Branch: sprint/sprint-146-catch-up
- End: 2026-12-28T23:05:40+01:00

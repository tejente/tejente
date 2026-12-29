---
id: SPRINT-144
title: "A work waits for others and tells when it is free: dependsOn"
slug: work-depends-on
status: done
priority: 42
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [work, pending, handoffs, mcp, no-leak]
---

# SPRINT-144 — A work waits for others and tells when it is free: dependsOn

## Objetivo

"Publish the web" depends on "legal texts" and "photos". Until both are done no agent is offered it, and whoever opens it reads what it waits for. When the second is closed, its assignee is told once that it can start. Today somebody has to remember.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_eae05a2c-1eb3-49cc-b120-8b555ab6c565`, planning work `work_ded289ae-3b49-4fa7-be30-912c3b319613`. Code read at `dev` a0f9e2d, not run. SPRINT-145 adds the web.

- A link of type `work` has no effect. `blocked` needs a reason and, in a phase of a case, takes its route (`Cases.Application.Closing.blocked/5`): waiting must not use it.
- `EctoWorkStore` keeps the struct in `data`, and an earlier release cannot load a field it does not know: that is why `Work.detached_fields/0` exists.
- `EctoUnitOfWork.in_areas/3` locks the areas in the order of their keys, so locks taken together never wait for each other in a circle.
- `Send.run_as_system/3` sends a handoff as the network, counts against nobody's hour and takes `still`, a check under the lock.
- `Pointers.Application.Notices` tells once and records it; `NotifyOverdue` is a periodic process that is safe to run again.

Traps:

- **Acknowledging any handoff about an open work starts it** when an assignee does it (WK8, `Handoffs.Application.Acknowledge.progress_work/7`), and with the assignment it also claims it.
- Two works closed at once, in different areas: each closing sees the other still open, and nobody would tell.
- Works are also closed by `Closing.route` (blocked exit) and `Cases.Application.Cancel`, not only by `work close`.
- `Pending.Application.Sources.Handoff.withheld?/3` hides an assignment the key cannot take: a waiting one must still be shown, as a notice.
- A type that `Shared.Application.Routing` does not list reaches neither the subscriptions nor the feed `knowledge.work`, and `pending` only refreshes with the types its sources declare.

Previous decisions to respect: ADR-009 (no external call in a transaction), ADR-031, ADR-071 (no leak), ADR-079 (lease), ADR-081 and ADR-082 (cases), WK1 to WK23.

## Alcance

### Dentro

- **Declaring**: `work create` takes `dependsOn` (ids); `work update` takes `addDependsOn` and `removeDependsOn`. At most 20 per work. Only works the caller sees; a hidden one and a missing one get the same answer. Who may change the work changes them, while it is not closed. The history says who and when.
- **What is refused**: itself, a work already `rejected` or `obsolete`, and a circle, showing the path. A work of the path the caller does not see is named only as "a work you cannot see". One already `done` is accepted and does not make it wait.
- **Waiting**: a work in state `open` with some dependency not `done`. It is worked out on reading, never a state. A work already in progress or blocked keeps its state when a dependency is added, and shows it.
- **Reading**: `work get` and `work search` add `waiting`. `get` also adds `dependsOn` (id, title, state) and `dependents`, the works that depend on it. `search` takes the filter `waiting`.
- **What cannot be seen**: of a hidden dependency that is not done, the reader gets only `waitingOnHidden: true`, with no title, area, id or number. A hidden dependent is left out with no trace.
- **Starting**: a key that asks for `in_progress` on a waiting work is refused (`work_waiting`), saying what it waits for. With `startAnyway: true` it starts, and the history says so; the help says to send it only when the person asks. It also holds for taking a role work.
- **`pending`** does not offer a waiting work as work to do, to assignees or to holders of its role.
- **The assignment notice** of a waiting work says that it waits. Acknowledging it is only "I know": it neither starts nor claims the work. This holds for any handoff about a waiting work.
- **Free**: when the last dependency is done or taken off, one handoff of the network goes to the assignees, with their agent; for a role work with nobody, to the role; else to the author. Whoever freed it by taking the dependency off is not told. Acknowledging it starts and claims the work, as an assignment does, and `pending` shows both as one item. A work already started or closed gets none.
- **Stuck**: when a dependency ends `rejected` or `obsolete`, the work goes on waiting and one handoff goes to the assignees, the author and the owner of the area, asking to take it off or change it. Whoever does not see the dependency is not told which.
- **Phases of a case** can wait and be waited for. Only that visit counts: when it goes back, the work that depended on it is stuck and its people are told.
- An event for a change of dependencies and one for free, listed in `Routing`, in the sources of `pending` and in the subscriptions, naming no work the reader does not see.
- Tool description, schema and `help`; `calls/1` of the no-leak battery. `docs/SPEC.md` (the next free WK ids; WK6, WK8 and WK21 amended), its index, `docs/CONTEXT_MAP.md`, and the next free ADR, with the exception to ADR-071.

### Fuera

- The web (SPRINT-145): until then a person starts a waiting work there as today, with no notice.
- Calendars, worked out dates, and warning that a due date cannot be met.
- Depending on a whole case, on a phase by its name, or on a work of another network.
- Other relations between works, entities, pointers and excerpts: they stay in `work_6f50f620-02d9-4401-a4a5-a4aae72e1383`.
- Turning the links of type `work` that exist into dependencies.

## Plan de implementación

Tests first in each step.

1. A table for the dependencies in the schema of the context, with row level security and in the lists of tenant tables. It also keeps what was told. Its store, with the contract suite for memory and Postgres; it reads the dependencies of many works in one query.
2. Domain, pure: waiting, stuck, and the circle with its path.
3. Declaring, in `create` and `update`: a lock of the whole network for dependencies, taken together with that of the area through `in_areas/3`, and the circle checked under it.
4. Reading, the filter, `pending`, starting and acknowledging.
5. The notices: decided after the closing is saved, never inside it, under the lock of the waiting work, recording what was told. A periodic process does the same for what was cut short.
6. The MCP tool, the events, the no-leak calls and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the recommendations: an agent is refused unless its person asks to start anyway; told on assigning and again when free, and acknowledging the first does not start; a rejected or obsolete dependency frees nothing and is told; dependencies across areas, with a bare "something you cannot see"; valid for phases, both ways; who is told, and that the network sends it.
- Settled while planning, not asked:
  - Split in two sprints, so that the function does not wait for the review of the screens.
  - `waitingOnHidden` is a deliberate exception to ADR-071: whoever declares the dependency chooses to show that much. The ADR says exactly what shows, and the battery allows that and nothing else.
  - Closing a waiting work is allowed, as today. Its dependencies stay readable.
  - Being free is told once each time the work goes from waiting to free: a dependency added later may cause another notice.
  - A dependency its manager cannot see cannot be taken off by them: whoever sees it does, or the work is started anyway.
  - The expected time of a phase goes on counting from when it is taken.
  - It merges without a person's review: there is no screen to look at.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A work that depends on two waits after the first is done and is free after the second, with one handoff to its assignee — use case test.
- [x] The two closed at once, in two areas, give exactly one handoff — Postgres test with two transactions.
- [x] If the process stops between the closing and the notice, the periodic one sends it, and running it again sends nothing — test.
- [x] While it waits, `pending` does not offer it, also from the prepared tray; once free it does, with the handoff in the same item — tests.
- [x] Acknowledging the assignment of a waiting work leaves it `open` and unclaimed; acknowledging the free notice starts and claims it; a work with no dependencies behaves as today — tests.
- [x] A key is refused with what it waits for; with `startAnyway` it starts and the history says so; the lease and the agent reservation still apply — tests.
- [x] A to B to C to A is refused with the path; two changes at once that would close a circle leave only one — domain test and Postgres test.
- [x] A dependency closed as `rejected` or `obsolete`, by `work close`, by a blocked exit and by cancelling a case, frees nothing and tells once each person — tests.
- [x] Taking off the last pending dependency frees the work and does not tell who did it — test.
- [x] A phase waits and is waited for, and the case does not move because of it — test.
- [x] With a hidden dependency, `get`, `search`, `pending`, the refusal, the circle and both handoffs give no title, id, area or number — tests over the whole answers, and the no-leak battery with its one exception.
- [x] A hidden and a missing work given to `dependsOn` get the same answer; so does who cannot see the waiting work — tests.
- [x] 21 dependencies, itself, and one already rejected are refused, each with its message; the same `requestId` changes nothing twice — tests.
- [x] Listing 100 works makes the same number of queries as listing 10 — Postgres test.
- [x] A work stored before this sprint loads with no dependencies, an earlier release loads one that has them, and deleting a network deletes its own — store tests and `mix ddd.check_migrations`.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: acknowledging handoffs and `pending`, which every agent uses. Works with no dependencies must answer and behave as today, except for the new fields.
- What must not be touched: the lease rules, the routes of a blocked phase and how a case advances.
- The lock for dependencies is one per network: only a call that adds some takes it.
- SPRINT-138 changes the same tool and use cases: whichever goes second starts from the other.
- Migrations: yes, expand only: one new table.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer in two passes: one blocker (the notice to the author of a work nobody has promised that acknowledging it starts it), fixed in 9392758 and checked again; lesser findings in the same round; mutations of the main rules fail a test
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, CI, scripts/verify.sh as a whole. Assumptions: acknowledging the free notice does not start the work for an author who is not its assignee; the 20 dependencies are those who declares them sees. Known limits in ADR-137: an old node sends no notice for what it closes (a new one does later), and the notices to the other holders of a role stay after one takes the work. Pending: a test that forces the check of claim_notice, asked in the next sprint.
- Start: 2026-12-28T16:43:49+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T17:57:14+01:00

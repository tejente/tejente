---
id: SPRINT-143
title: "See in which phases the cases of a workflow get stuck: workflow phase-times"
slug: phase-times
status: done
priority: 43
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [workflows, cases, mcp, no-leak]
---

# SPRINT-143 — See in which phases the cases of a workflow get stuck: workflow phase-times

## Objetivo

An agent answers where the cases of a workflow lose their time: "This quarter planning takes 1 day and implementation 6, 4 of them waiting for somebody to take it; 3 of every 10 cases go back from review". Today that takes opening the cases one by one, and the expected times are set by eye.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28, with the name `workflow stats`. Case `case_16e4fb52-0aa3-45a1-8113-182bf98aa233`, planning work `work_6f607611-71b8-4715-8d1f-ab449318c21c`. Code read at `dev` 33f6b64, not run.

- `Cases.Domain.Case` keeps `steps` (`phase`, `visit`, `work_id`, `opened_at`, `closed_at`, `outcome`) and a history with `:blocked` and `:late` entries, by phase name.
- The history of each phase work has a `:state` entry with `from` and `to` for every move, so the time waiting, in progress and blocked can be told, also for closed works. `Work.was_late?/2` says whether it passed its expected time.
- `Cases.Application.Status` counts cases by workflow with the permissions this needs; `d.work.get_many` reads many works at once.
- `Workflows.Application.Support.visible!/4` finds a workflow by id, also an archived one, hiding what the actor does not see.

Traps:

- `Case.cancel` does not close the step under way: its `closed_at` stays nil, and it is not open. `Support.step_view` ends it at `ended_at`.
- A work may be closed without ever being taken (`open` to `done`): its whole time would look like waiting.
- A blocked exit closes the work without a `blocked` state; the step has the outcome `:blocked`.
- An upgrade may rename the current step (`was` keeps the earlier names), and the entries written before keep the old name.
- A visit after the first comes from a blocked exit or from `case-resume`.
- `CaseStore.list` filters by area and state only.

Previous decisions to respect: ADR-081 (cases), ADR-082 (timing and blocked routes), ADR-087 (resume), ADR-131 (upgrade), ADR-025 and ADR-071 (no leak).

## Alcance

### Dentro

- **Action `phase-times` of `workflow`**, a read with the permissions of `status` (`knowledge.workflow.read` and `knowledge.work.read`). It takes `id` or `area`, one of them, and optionally `since`, `until` and `version`.
- **Period**: the last 90 days unless given. A visit of a phase belongs to it by when it ended, and a case by when it ended. A `since` after `until` is refused. The answer says the period used.
- **For each phase**, over the visits closed as `done` or left by a blocked exit in the period:
  - how many, and how many of them were a second visit or later;
  - the median time, from 5 visits, and the 90th percentile, from 10; below that, only the counts and a notice;
  - the median time waiting, in progress and blocked, over the visits whose work was taken, and how many were closed without being taken;
  - how many were blocked at least once, and how many passed their expected time.
- **Apart, for each phase**: the visits open now and for how long the median and the oldest have been; the ones closed `rejected` or `obsolete`; the ones a cancelled case left.
- **For the cases**: how many ended and were cancelled in the period, the times of the ended ones with the same minimums, and how many are open and stuck now.
- **Versions**: phases are grouped by name across versions, in the order of the approved one, then the others marked as gone from it. The answer says which versions are mixed. `version` leaves only the cases that follow that one now. An unknown version is refused.
- **Times** in seconds, as `case-get`, and calendar time: nights and weekends count, and the answer says so.
- **No people**: no person, role, key, case or work appears, and there is no filter by them. The help says that the times measure the process and are not for judging anybody, more so when one person answers for the whole phase.
- **Reading**: the cases that matter are filtered in the database, and the works are read together, not one by one. Beyond 2,000 cases the call is refused asking for a shorter period, never cut in silence.
- `status`, its help and its description point to `phase-times`, and the other way round.
- `calls/1` of the no-leak battery. `docs/SPEC.md` (the next free WF ids) and its index; an amendment of ADR-082 or the next free ADR, whichever fits.

### Fuera

- Any figure or filter by person, role or agent.
- Comparing workflows, or areas.
- Working hours, holidays or time zones.
- Changing the expected times, or suggesting them.
- Notices and subscriptions.
- A web screen.
- Keeping computed figures: they are worked out on each call.

## Plan de implementación

Tests first in each step.

1. The times of one visit from its step, its work and the history of its case, pure: total, waiting, in progress, blocked, taken or not, late.
2. The figures of a set of visits and cases, pure: counts, median, percentile, minimums, versions.
3. The filter of the case store, in memory and Postgres, with its contract test.
4. The use case and the action, its description, help and hints.
5. The no-leak calls and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the recommendations: the name `phase-times`; phases of one person are shown without names; works never taken counted apart; 90 days by when the phase ended; grouped by phase name with a notice of the versions; times from 5 visits and slow ones from 10; no web for now.
- Settled while planning, not asked:
  - A phase closed `rejected` or `obsolete` does not enter the times: it did not finish.
  - A visit left by a blocked exit does enter them: it is time the case spent there.
  - The time a case is stuck between two visits belongs to no phase; it is in the time of the whole case.
  - A work put back to `open` is waiting again.
  - A renamed phase counts with the name its step has now.
  - Whoever sees the area may ask, as with `status`.
  - It merges without a person's review: there is no screen to look at.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With cases of known times, the counts, median, 90th percentile, waiting, in progress and blocked times match the ones worked out by hand in the test — domain tests.
- [x] A work taken, given back, taken again, blocked and unblocked adds each stretch to its state, and the three add up to the total — domain test.
- [x] Works closed without being taken count in the total, not in the split, and the answer says how many — test.
- [x] A case that goes back by a blocked exit counts one block and a second visit; a resume counts a second visit and no block — use case tests.
- [x] A phase late once and one late twice in the same visit count one late visit each — test.
- [x] The phase a cancelled case was on is neither open nor finished — test.
- [x] A visit that ended out of the period does not count, though its case ended in it; open ones appear whatever the period — tests.
- [x] With 4 visits there is no median, with 5 there is; with 9 there is no 90th percentile, with 10 there is; the notice says why — tests.
- [x] Cases of two versions are grouped by phase name and the answer says so; `version` leaves one; a phase gone is marked; a phase renamed by an upgrade keeps its blocks — tests.
- [x] A workflow with no case answers with zeros, and an archived one answers by its id — tests.
- [x] The answer holds no id or name of a person, role, key, case or work — test over the whole answer.
- [x] Who does not see the area gets the same as for a workflow that does not exist, and the no-leak battery passes with the new calls — battery.
- [x] A key without either permission is refused naming it — MCP test.
- [x] The number of queries does not grow with the number of cases, and 2,001 cases are refused — Postgres test, with the limit lowered if needed.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: tests that pin the list of actions or the help of `workflow`.
- What must not be touched: what a case or a work stores, and what `status`, `case-get` and `case-search` answer.
- In a phase that one person does alone, its times are that person's. Who sees the area can already see it case by case.
- The times are as good as the use: a work taken late, or never, tells little about the work itself.
- Migrations: no, unless the filter needs an index; then only added, with the lock file reviewed.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer in two passes: one blocker (visits left out of the split when the clock changed second between closing the work and the step), fixed in ea5f602 and checked again through the real use cases with a moving clock, in memory and Postgres; lesser findings in 4bc5a34 and e6f3009
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole, the plan of the query on a large table. Known limits: every open case counts against the 2,000, whatever the period; case-upgrade with a NUL byte in workflowId answers internal_error, as before this sprint.
- Start: 2026-12-28T15:56:29+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T16:43:48+01:00

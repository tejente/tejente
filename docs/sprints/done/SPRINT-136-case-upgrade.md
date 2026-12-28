---
id: SPRINT-136
title: Open cases can move to the approved version of their workflow
slug: case-upgrade
status: done
priority: 50
created_at: 2026-12-27
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [workflows, cases, mcp]
---

# SPRINT-136 — Open cases can move to the approved version of their workflow

## Objetivo

Who decides in an area moves one open case, or all of a workflow, to its approved version with `workflow case-upgrade`, keeping the phase, the work under way and the history. A case stopped because its responsible left no longer has to be cancelled.

## Contexto

Requested by Ricardo on 2026-12-27. Case `case_259b6696-6f8f-46b5-83b5-c015c308bb1f`, planning work
`work_4bf96584-7fc9-4aa9-91b8-e0485debac38`. Code read at `dev` feff3fd.

- A case keeps `version_id` and `version` from birth (WF18, ADR-081) and every rule of it is read through them (`Cases.Application.Support.phases/3`). ADR-087 and the help of the tool say that a case whose responsible left for good can only be cancelled. This sprint changes both.
- **An approval could be skipped.** `Work.Application.Close` calls `closing.check!/5` before the transaction, and `Closing.advance/5` reads the case again inside it without asking about the approval again. It is safe today only because the version never changes. `check_block!/3` and `blocked/5` have the same shape.
- **Works of phases that are gone.** `work get` calls `Closing.asks/2` for any phase work, closed ones too, and `record/5` reads the phase as well: with a version that lacks the phase, `Support.phase/4` gives nil and they fail. `Diagrams.CaseSheet` draws the visits under the phases of the version, so those of a missing phase would disappear.
- The nearest use case is `Cases.Application.Resume` (who may, area lock, reading again under it, idempotency, handoff after the transaction).
- Previous decisions to respect: ADR-071 (no leak), ADR-080, ADR-081, ADR-082, ADR-087, ADR-125.

## Alcance

### Dentro

- **`workflow case-upgrade`** (`requestId`, and `id` of a case, or `workflowId` for all its open cases; optional `phase`, only with `id`; optional `dryRun`). The target is always the version that rules (`WorkflowVersion.live/1`).
- **What it does to a case**, in one transaction under the lock of the area, on the case read again: changes `version_id` and `version`, writes `upgraded` in the history (`from`, `to`, and the phase before and after if it was renamed) and emits `CaseUpgraded`.
- **The phase**: the current one (the stalled one, in a stalled case) must exist by name in the new version. If it does not, `phase` names its equivalent there; the current step, its open work and `stalled` take the new name. Giving `phase` when the name still exists is refused. Without an equivalent, the case is refused and stays as it was.
- **The work under way** keeps its title, description, acceptance and expected time. If it is `open`, nobody has taken it and it is still with whoever the old version named, it goes to the responsible of the new version when that is another one, with its handoff after the transaction. A work taken, blocked or reassigned by hand is not touched. If the new responsible is not available, the case is refused (`responsible_unavailable`).
- **A stuck case** is upgraded and stays stuck: `case-resume` then checks the new responsible.
- **Several cases**: each in its own transaction. The answer says, by case, `upgraded`, `already_current` or `refused` with the reason. At most 100 in a call, oldest first, and how many are left.
- **`dryRun`** answers the same without writing, sending or using up the `requestId`.
- **Closing and blocking ask again under the lock** whether the phase needs approval, with the version the case has then; if it does and the key may not decide, nothing is written (`approval_required`).
- **Reading tolerates phases that are gone**: `work get`, `case-get`, the cases panel and `case-diagram` show the steps of a phase the version no longer has, with its name; a closed work asks for nothing.
- **Who is behind**: approving a version answers also how many open cases follow an earlier one and names `case-upgrade`; `case-get` and `case-search` add `behind: true`, and `status` how many are.
- `CaseUpgraded` in the history, the panel (`upgraded`, in English and Spanish) and the MCP event `knowledge.workflow`, with its payload frozen in `test/fixtures/events/`.
- Tool description, schema, `help` and `calls/1` of the no-leak battery. `docs/SPEC.md` (WF18 amended and the next free WF ids), its index, `docs/CONTEXT_MAP.md`, and the next free ADR, which amends ADR-081 and ADR-087.

### Fuera

- Upgrading by itself, going back to an earlier version, choosing one in between.
- Moving a case to another phase, or rewriting its open work.
- Mails and `pending` items about cases that are behind; `case.upgraded` in the subscriptions by e-mail.
- New screens or buttons.
- Hanging works, gaps and entities from a case (`work_b591d3be-3d18-4c69-bebc-6939bfb6bef0`).

## Plan de implementación

Tests first in each step.

1. Closing and blocking ask for the approval again under the lock, and reading tolerates a missing phase. It changes nothing yet for who uses it.
2. The pure rule: a case, the old version, the new one and the optional `phase` give the upgraded case, or why not.
3. The use case for one case: lock, idempotency, the open work, event and handoff.
4. Several cases and `dryRun`, with the same rule for the preview and the real run.
5. `behind`, the answer of `decide`, the event, the tool, the panel and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-27 (chat), accepting the recommendations: who decides in the area; the open work keeps its text and changes hands only if nobody took it; the new rules apply to closing it; the equivalent phase only when the old name is gone; refused when there is none; preview and cases one by one; whoever approves is told and lists mark it, with no mails or pending items; merge if CI passes.
- Settled while planning, not asked:
  - Same permissions as `case-resume`: `knowledge.workflow.read` and `knowledge.work.write`, plus deciding in the area. Being the starter of the case is not enough.
  - A case already in the approved version is not an error.
  - The cases of an archived workflow can be upgraded to its last approved version.
  - The steps already done keep the name of their phase; a renamed phase counts its next visit from the step that was renamed.
  - Who approves is told a number of cases of that area only, which they see.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A case born in version 1 is upgraded to 2, and closing its work opens the next phase of version 2 — use case test. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF56 a case born in version 1 moves to 2, and closing opens the next phase of 2".
- [x] A case stalled because its responsible left is upgraded to a version that names another person and `case-resume` opens the work for them — use case test. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF61 a stalled case is upgraded, stays stuck and resumes for the new person".
- [x] An open, untaken work goes to the new responsible (person to person, person to role, role to person), with one handoff, also when the call is repeated — tests. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF58 an open work nobody took goes …" (person to person, person to role, role to person) and "WF56 a handoff that failed goes out once when the call is repeated".
- [x] A work taken, blocked or reassigned by hand keeps its people, text and expected time — tests. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, the five "WF57 …" tests (taken, role taken, blocked, reassigned, role work given by hand); `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_rule_test.exs`, "WF57 …".
- [x] A renamed phase is refused without `phase` and upgraded with it, and its open work closes and advances; `phase` is refused when the current name still exists or the one given does not — tests. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF59 a renamed phase is refused without phase …", "WF59 upgraded with phase, its open work takes the name, closes and advances", "WF59 phase is refused while the name exists, or for a phase the version lacks".
- [x] A phase that is gone, or a responsible not available, refuses the case and writes nothing — tests that compare the stored case and work. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF59 a renamed phase is refused without phase and writes nothing", "WF60 a responsible who is not available refuses the case and writes nothing".
- [x] With several cases, one refused does not stop the others and the answer says why; more than 100 says how many are left — tests. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF63 one refused does not stop the others, and the answer says why", "WF63 a call takes 100, oldest first, and says how many are left".
- [x] `dryRun` writes nothing, sends nothing and lets the same `requestId` be used after; its answer matches the one of the real run — test. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF64 dryRun writes and sends nothing, and leaves the requestId for the real run", "WF64 dryRun of one case answers as the real run, refusals included".
- [x] A close checked before the upgrade and saved after it cannot close without approval a phase that now needs it; the same for leaving it by its blocked exit — tests that interleave both, on Postgres. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_lock_test.exs` (Postgres), "WF55 a close checked before the change cannot close without approval", "WF55 a block checked before the change cannot leave by the exit without approval".
- [x] Two upgrades at once, and an upgrade with a cancel, leave one history entry and a valid case — test on Postgres. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_lock_test.exs` (Postgres), "WF63 upgrades at once, of one case or of all, leave one history entry", "WF63 an upgrade with a cancel leaves a valid case".
- [x] A done or cancelled case is refused, and is not in the group of a workflow — test. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF56 a done or cancelled case is refused".
- [x] `work get` of a closed work whose phase is gone answers; `case-get`, the panel and `case-diagram` show that step — tests. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF55 work get answers its closed work, which asks for nothing", "WF55 case-get shows the step of the gone phase"; `apps/tejente_web/test/tejente_web/live/cases_live_test.exs`, "WF65 the panel shows the change of version and the steps of gone phases, in en and es"; `apps/tejente_web/test/tejente_web/diagrams/sheet_test.exs`, "WF55 the steps of a phase the version no longer has are drawn, with its name"; `apps/tejente_web/test/tejente_web/mcp/case_tools_test.exs`, "WF55 WF63 a whole workflow moves, and a case whose done phase is gone still reads".
- [x] Who does not decide in the area gets `forbidden` and who does not see it `not_found`, the same as for a missing one — tests and the no-leak battery. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF62 only who decides in the area; not the starter", "WF62 who does not see the area gets the answer of one that does not exist"; `apps/tejente_web/test/tejente_web/mcp/case_tools_test.exs`, "WF62 WF68 …"; `apps/tejente_web/test/tejente_web/mcp/no_leak_test.exs` with the `case-upgrade` calls of `test/support/no_leak_world.ex`.
- [x] Approving a version answers how many open cases are behind, `behind` appears in `case-get`, `case-search` and `status`, and it goes away after the upgrade — MCP tests. — Evidence: `apps/tejente_web/test/tejente_web/mcp/case_tools_test.exs`, "WF66 WF67 approving says who is behind, and the marks go after the upgrade".
- [x] `case-search` makes the same number of queries for 2 and for 20 cases of the same workflow to work out `behind` — test. — Evidence: `apps/tejente_knowledge/test/tejente/knowledge/case_upgrade_test.exs`, "WF67 case-search reads the versions once, for 2 cases as for 20".
- [x] `CaseUpgraded` reaches the MCP event without names or texts, and its payload is frozen — test and `mix ddd.check_migrations`. — Evidence: `apps/tejente_web/test/tejente_web/mcp/workflow_events_test.exs`, "WF65 a case moved to a new version reaches the event with no name or text"; `test/fixtures/events/knowledge.case_upgraded.json`; `mix ddd.check_migrations`: "lint, lock, shape, drift, events — no issues".

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand: nothing before the merge.

## Riesgos y límites

- A work under way may carry a text of the earlier version and be closed with the rules of the new one: the answer of the upgrade says which cases have one.
- What could break: closing and blocking a phase work, which every case goes through.
- What must not be touched: the texts of the works, the stored versions and the cases nobody asked to upgrade.
- Migrations: no. An earlier release reads an upgraded case and follows its new version, but has neither the second check of the approval nor the tolerance to phases that are gone: during a rolling deploy, no case should be upgraded until every node has this release.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-onboarding-and-cases
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-134 to 137, `feat/onboarding-and-cases` to `dev`
- CI: not run
- Review: sprint-reviewer, one blocker (a repeated group call did not check again who calls), fixed in 1936d1c and read by the orchestrator
- Merge (commit): none
- Notes / blockers: known limits, in ADR-131: a close refused by the second check may leave the claim it proposed; more than 100 refused cases keep a group call from the rest. If a newer version is approved between a group call and its repeat, the answer still shows the number of the first one. Local tests with --stale before the fix and by file after it; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole.
- Start: 2026-12-27T22:34:30+01:00
- Branch: feat/onboarding-and-cases
- End: 2026-12-27T23:12:14+01:00

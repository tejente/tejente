---
id: SPRINT-111
title: "The instance menu shows the state of the instance, its notices and the system check"
slug: instance-menu-state-and-system-check
status: done
priority: 29
created_at: 2026-12-23
depends_on: [SPRINT-108]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: S
tags: [web, navigation, ops]
---

# SPRINT-111 — The instance menu shows the state of the instance, its notices and the system check

## Objetivo

The instance administrator sees at a glance, on `/admin`, the version, the networks, the mail and the events, which
tiles need attention and why, and can run the system check again whenever they want.

## Contexto

- Case `case_dfbd03ef-2339-4ae6-b7f2-e7d09f72bc1e`, planning work `work_9ec93894-b8b0-4526-89b8-6c37995d9593`.
  Code read at `dev` 9d4d1bc.
- Design: canvas "Tejente: rediseño para miembros", screen "Variante · Menú en cuadrícula del administrador de
  instancia" (`MenuInstancia`), https://claude.ai/artifact/4DrJ7mgsQrVxjY4wcXpGMj, states "Menú con avisos" and
  "Menú, todo en orden". The texts needed are in this file; the look is the `cj-*` style of the grid menu.
- SPRINT-108 creates the `/admin` grid menu (tiles Networks, AI costs, Event delivery, Settings, each by
  permission) with the look of that screen. This sprint adds to that page; it does not rebuild it.
- Paths below are under `tejente/apps/tejente_web/lib/tejente_web/`. What already exists:
  - `TejenteWeb.BuildInfo.info/0`: full version and commit (shown today in the footer of `Layouts`).
  - `TejenteWeb.Setup.Checks`: `ids/0` (database, vault, ai, mail, url), `run/0` (through `Setup.Runner`, one run
    at a time) and `passed?/1`; used today only by `SetupLive` during the onboarding.
  - `AdminAiCostsLive` already computes a budget status per network (`:warn`, `:over`) from each network's budget
    and its warning percentage.
  - `OutboxLive` reads dead deliveries per outbox (`EventBus.Admin.dead/1`).
  - `AdminNetworksLive` lists networks with their status and member count. A network may have no administrator while
    its first invitation is pending (the last admin cannot be demoted: `SetNetworkAdmin`).

## Alcance

### Dentro

- State strip on `/admin`, under the greeting, one cell each: Version (version · short commit), Networks ("N in use
  · M suspended"), Mail ("✓ configured" / "! not configured"), Events ("✓ on time" / "× N failed"). Cells shown only
  with the permission of the tile they summarise (same rules as SPRINT-108); version always.
- Notices on the tiles, each with symbol and word, and a thick bottom edge in the state colour:
  - Networks: "! N networks without an administrator" when a network in use has no member who is admin.
  - AI costs: "! <network> at P % of its budget" for the network with the highest share among those in `:warn`, and
    "× <network> over its budget" when one is `:over` (over wins); with several, "and N more".
  - Event delivery: "× N failed" when there are dead deliveries in any outbox.
  - With nothing to say: "✓ all have an administrator", "✓ all within budget", "✓ on time".
- The greeting line summarises the notices ("There are 3 notices: …") or says "All in order".
- `/admin/system`: the system check after the onboarding. Same results and texts as the check of `SetupLive`
  (reuse its component, extracting it if needed), run when the page opens and with "Check again", off the LiveView
  process as in `SetupLive`. Only for who holds `networks.network.create` (the permission that guards `/setup`).
  Header and grid icon as the other `/admin` pages.
- A "System check" large tile on `/admin` for the same people, with "✓ N of N in order" or "! N need attention" from
  the last run in this session, or "Run the check" when it has not run yet. Opening the menu does not run the check.
- Gettext (es), `docs/SPEC.md` (the requirements of the strip, the notices and `/admin/system`, with the next free
  ids) and `docs/SPEC_INDEX.md` if needed.

### Fuera

- Frequent-task tiles and a "Your account" group (discarded: they repeat buttons of each screen and the avatar).
- Changing what any check, budget or outbox computes, or acting from the menu (retry, suspend…).
- Notifying the administrator by mail or elsewhere.

## Plan de implementación

1. Tests first (red): strip cells and their permissions, each notice and its "all in order" text, the greeting
   line, `/admin/system` access and results, the System check tile states.
2. A small read module for the menu (counts and notices), fed by the existing reads; no new use case in a context
   unless a needed count is missing (see Riesgos).
3. Strip, notices and greeting on the menu of SPRINT-108.
4. `/admin/system` reusing the setup check component; the tile.
5. CSS with the `cj-*` tokens, Gettext, SPEC.

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat), accepting these recommendations: a separate small sprint after SPRINT-108 instead of
  growing it; the system check reachable at `/admin/system` reusing the setup checks, only for the instance
  administrator; the three notices (network without an administrator, budget in warning or over, failed events);
  no frequent-task or account groups; the state strip with data that already exists.
- Settled while planning: the budget notice uses the status `AdminAiCostsLive` already computes, not a new fixed
  80 %; the menu does not run the system check by itself, so opening it stays cheap.

- Settled while implementing (brain-fra, 2026-12-23). Doubt: with several networks at their budget, what does
  «and N more» count? Decision: the others in the same state as the one shown, so that «over its budget and 1
  more» never counts a warning as over. Why: it is the reading the sentence allows; one line to change.
- Settled while implementing (brain-fra, 2026-12-23). Doubt: what is «the last run in this session»? Decision:
  the last run of `/admin/system` under this sign-in, kept in the memory of the server; the check of the
  onboarding does not count. Why: the literal reading, no migration, easy to widen.
- Settled while implementing (details the sprint leaves open; none changes what it states):
  - Only a network in use (not suspended) counts as without an administrator; administrator is the membership
    flag, as `FirstAdminStatus` reads it.
  - «N need attention» counts warnings too: only a correct check is in order.
  - The greeting line counts the three notices of the sprint: not the mail cell nor the system check.
  - The new read is `Networks.Application.SummarizeNetworks` (`networks.network.list`) with one new query,
    `MembershipRepository.networks_with_admin/0`. An account that reads AI costs and may not list networks sees
    the network id in the notice.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The strip shows version and commit to everybody on `/admin`, and the other cells only with their permission —
  LiveView tests with `instance_admin` and an account with only `knowledge.ai_cost.read`.
- [ ] Each notice appears with its data and disappears when the cause is gone (network gets an admin, budget back
  under its warning, dead deliveries retried or discarded) — LiveView tests with fixtures for each.
- [ ] The greeting line counts the notices, or says all is in order — LiveView test.
- [ ] `/admin/system` runs the checks on open and on "Check again" and shows the same results as the onboarding
  check; an account without `networks.network.create` is sent away — LiveView tests with stubbed checks.
- [ ] The System check tile shows "Run the check" before a run and the result after one, and opening `/admin` does
  not run the checks — LiveView test that counts runs.
- [ ] The new pages pass the accessibility and contrast tests — `screens_accessibility_test.exs`.
- [ ] Every new text is translated — the `mix gettext.check` step of `scripts/verify.sh`.
- [ ] `scripts/verify.sh` is green — real output in the PR.
- [ ] The person who reviews the PR compares the menu with notices, all in order, and `/admin/system` with the
  canvas, also at 390 px — screenshots in the PR.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
scripts/verify.sh
```

And by hand, with the development server: sign in as the instance account, open `/admin` with and without a
network lacking an administrator, and `/admin/system`. Expected result: matches the canvas screen `MenuInstancia`.

## Riesgos y límites

- Counting the networks without an administrator may need a read the web does not have today (the network list
  carries the member count, not the admins). If so, add the narrowest read to the networks `Application` boundary,
  with its permission (`networks.network.list`), and say so in the PR; never read a network's content.
- The menu must stay cheap: the strip and notices come from aggregate reads, one per source, not one per network.
- The instance account belongs to no network (SPRINT-100): nothing here may show claims or member names.
- Migrations, schema or public API changes: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-23 (chain SPRINT-105..111 on one branch, by the user's request)
- Branch: sprint/chain-105-111
- Worktree: ../tejente-chain-105-111
- Executor agent: sprint-executor (sonnet)
- PR: https://github.com/tejente/tejente/pull/49 (single PR for the chain)
- CI:
- Review: sprint-reviewer, no blockers left; findings fixed before the next sprint
- Merge (commit):
- End: 2026-12-24
- Notes / blockers: auto_merge false; left for human review

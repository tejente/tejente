---
id: SPRINT-133
title: "AI credit 3/3: networks and instance see the credit, what is used and why it stopped"
slug: ai-credit-on-the-screens
status: done
priority: 58
created_at: 2026-12-27
depends_on: [SPRINT-132]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [ai, web, networks]
---

# SPRINT-133 — AI credit 3/3: networks and instance see the credit, what is used and why it stopped

## Objetivo

The administrators of a network with credit see how much it had, how much is used and what to do when it ends, and the instance account sees the same for each network, without anybody else reading amounts.

## Contexto

Requested by Ricardo on 2026-12-27. Case `case_397935e6-db99-4f8a-a435-14be42033bd2`, planning work
`work_6fe70db7-609a-48cb-94df-591fb6ae8c48`. Code read at `dev` a7a69a0. Specification in custody:
`document_f675f2d7-04ec-471c-b03d-91eda4bc7ea1` (area `sprints`); where it and this file differ, this file rules.

- SPRINT-131 stops the calls and SPRINT-132 grants the credits. Until this sprint, a spent credit is only seen in the error of a search or an import.
- Page of the network: `TejenteWeb.NetworkAiKeyLive` (`/n/:network/settings/ai`). Notice on every screen: `NetworkAiKey.alert/1`, loaded by `NetScope` and drawn by `Layouts.net` (`ai_key_alert`). List of the instance: `AdminNetworksLive` (`ai_key/1`).

## Alcance

### Dentro

- **Settings > AI of a network with credit**, for its administrators: credit, used and left, in USD. And its state: in use; not being used because the network pays with its own key; spent; or stopped by the monthly limit of the instance. What is left is never shown below zero. The amount of the cap is not shown.
- **Removing the own key** of a network with credit says what happens then: the credit left is used, or the AI stops if none is left. Without credit in a network of open origin, it says that the AI stops.
- **Notice on every screen**, only for administrators and only one at a time, with the way to Settings > AI: credit spent, or stopped by the monthly limit. An own key that fails keeps its notice of today. With a working key of its own there is no notice.
- **`/admin/networks`**, for networks with credit: credit, spent, left and one of the four states. Never the key nor its last characters.
- The spend is asked for all the networks in one query, not one for each.
- Texts in English and Spanish; `docs/SPEC.md` (the next free OR ids), its index and the guide or README where they describe these screens.

### Fuera

- Changing or topping up a credit, telling by e-mail that it is ending, a notice before it is spent.
- Showing the credit through MCP.
- The page of costs and its CSV.

## Plan de implementación

Tests first in each step.

1. `knowledge`: spend with credit of one network and of all of them, in one query; the web function that joins it with the credit of `networks` and gives the state.
2. Settings > AI and the notice on every screen.
3. `/admin/networks`.
4. Gettext and docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-27 (specification): the administrators of the network see granted, used and left; the other members see no amounts, only the error; the instance account sees the state of each network; the exact cap is not told to the networks.
- Ricardo, 2026-12-27 (chat), accepting this recommendation: he reviews the screens before the merge.
- Settled while planning, not asked: amounts with two decimals, and "less than 0.01" for a smaller spend; the state is worked out in one place for the three screens.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Settings > AI shows credit, used and left, and each of the four states — LiveView tests, one per state.
- [x] A spend over the credit shows 0 left — test.
- [x] A member who is not an administrator sees neither amounts nor notice, and the administrator of another network cannot open the page — tests.
- [x] The notice appears when the credit is spent and when the cap is reached, never two at once, and goes away after saving a key that works — LiveView tests.
- [x] The page of the network does not contain the amount of the cap — test.
- [x] `/admin/networks` shows the credit and its state, with the same number of queries for 2 and for 20 networks with credit — test.
- [x] A network of the instance, and one of `visitor_key`, show what they show today — tests.
- [x] Every text has its Spanish translation and the accessibility tests pass — i18n and `screens_accessibility_test.exs`.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo looks at Settings > AI and `/admin/networks` with a network in each state, on desktop and on a phone, in English and Spanish.
- Expected result: each state says who pays now and what to do to go on.

## Riesgos y límites

- What could break: the notice of a missing or failing key (AIK4, AIK6), which shares its place.
- The notice is worked out on every screen: for networks without credit it must add no read of the spend.
- What must not be touched: the stop of SPRINT-131 and the costs pages.
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-27T18:29:20+01:00
- Branch: `feat/ai-credit`, one branch for SPRINT-131 to 133 by the user's order
- Worktree: ../tejente-ai-credit
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-131 to 133, `feat/ai-credit` to `dev`
- CI: see the pull request. Local, before it: `mix test --stale` with `TEJENTE_TEST_S3=off`, `mix test --only outbox_e2e` (2 tests, both of the event bus), format, compile with warnings as errors, credo, gettext, boundaries and `ddd.check_migrations`, green
- Review: independent (sprint-reviewer), of the sprint and of the seams of the chain, no blockers. Three suggestions were applied: the text of a network with its own key under the monthly limit, the README on when that notice goes, and a stricter test of the queries
- Merge (commit): see the pull request
- Notes / blockers:
  - Pending, before the merge: the by-hand check of Ricardo, `scripts/verify.sh` as a whole and the S3 tests. The screens were captured in a browser on 2026-12-27 with one network in each state, in a local installation with no call to OpenRouter.
  - A spend that cannot be read stops the AI but gives no notice on every screen: the sprint lists only the spent credit and the monthly limit. Settings > AI and `/admin/networks` do say it.
  - Used and left are rounded each on its own, so they may add up to a cent more than the credit.
  - An open screen does not refresh its amounts by itself.
- End: 2026-12-27T19:05:08+01:00

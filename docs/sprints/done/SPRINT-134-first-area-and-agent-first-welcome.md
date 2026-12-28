---
id: SPRINT-134
title: "Onboarding 1/2: a new network is born with an area and the welcome connects the agent first"
slug: first-area-and-agent-first-welcome
status: done
priority: 57
created_at: 2026-12-27
depends_on: [SPRINT-132]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [onboarding, web, networks]
---

# SPRINT-134 — Onboarding 1/2: a new network is born with an area and the welcome connects the agent first

## Objetivo

Whoever creates a network on the web can save and approve a first criterion with their agent at once, without creating an area before, and is asked to invite people after connecting the agent, not before.

## Contexto

Requested by Ricardo on 2026-12-27. Case `case_f4095201-fd1c-4d48-9a23-ad6be666ea59`, planning work
`work_ec168f92-6247-4e8b-bb46-892bc2a01c37`. Code read at `dev` 3ca7c5a.

- **No area today.** The three screens that create a network (`SetupLive`, `AdminNetworksLive`, `SignUpLive`) pass no areas, so `Settings.new/2` leaves `areas: []` and nothing can be saved. Creating one needs `networks.area.manage`; an OAuth connection (Claude, ChatGPT) only has it when the person ticks "Administer the network" or "Everything", which come unticked. `write` and `decide` come ticked.
- Both ways of creating a network store it through `NewNetwork.save/4`, which also puts in the catalog the roles its areas name.
- **The welcome today** (ON19–ON36): `/n/:network/welcome` invites (`WelcomeLive`), `/n/:network/welcome/agent` connects (`WelcomeAgentLive`) and ends the onboarding on connection (ON32). So the team is invited to an empty network.
- The address of the agent step carries a signed reference (`?key=`, `?wait=`) that goes on waiting after a reload (ON30, ON31, ON34).
- Previous decisions to respect: ADR-032 (the instance account does not enter networks), ON20 (only an administrator by membership), ON25 (a link or a key is in no address, flash or log), ADR-071 (no leak).
- SPRINT-132 changes `OpenNetwork` and the sign-up screens: this sprint starts from its result.

## Alcance

### Dentro

- **A first area**, `general`, owned by `role:admin`, with the default policy and a description, in every network created from the three screens. It is stored in the same transaction as the network. `CreateNetwork` and `OpenNetwork` take it as an optional input: a caller that passes none, or that passes its own areas, gets what it gets today.
- **The welcome in the new order**: step 1 connects the agent, at `/n/:network/welcome`; step 2 invites, at `/n/:network/welcome/invite`. `/n/:network/welcome/agent` redirects to step 1 and keeps its query.
- **Connecting no longer ends the onboarding**; it leads to step 2. The connected screen shows the first request to copy and "Continue". The onboarding ends in step 2, with "Enter the network" or "I will do it later", and with "I will do it later" of step 1, as today.
- **Coming back**: opening step 1 without a reference, when the person already has a full key that has been used or an OAuth connection in this network, goes to step 2. So who leaves to talk to the agent comes back to the invitation.
- **The first request** to copy becomes: "Help our network give its first useful answer: ask me what people keep asking me, propose the criteria and, once I approve them, ask the network." It works without SPRINT-135.
- **Step 2** says that people will find it more useful once the network can answer something, and that they can also be invited later from the members screen.
- Texts in English and Spanish. `docs/SPEC.md` (ON22, ON27, ON28, ON32, ON36 and the next free ON ids for what is new), its index and the next free ADR, for the first area and the order.

### Fuera

- Adding an area to networks that exist, or to those created without going through a screen.
- `whoami`, any MCP tool and the network skill (SPRINT-135).
- How the invitations, the keys and the wait for the agent work: only their place changes.
- Changing which OAuth permissions come ticked.

## Plan de implementación

Tests first in each step.

1. `networks`: the first area as a pure function of the settings domain, and the optional input in `CreateNetwork` and `OpenNetwork`.
2. The three screens pass it.
3. Routes and order of the welcome, the redirect of the old address, and the return to step 2.
4. The connected screen, the first request and the text of step 2.
5. Gettext and docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-27 (chat): networks born with the area "General", of the administrator; agent first and invitations after; he reviews the screens before the merge.
- Settled while planning, not asked:
  - The id is `general`, the same in every language: areas have no name apart from the id. Its description is written in the language of the page that creates the network.
  - It is an ordinary area: it can be changed and retired like any other.
  - The rule is an input of the use cases, not a default, so the tests and callers that need an empty network do not change.
  - Nothing new is stored about the step where the person is: it is worked out from their keys and connections.
  - A network whose onboarding is under way when this is deployed goes on in the new order.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A network created from each of the three screens has exactly the area `general`, owned by `role:admin`, with a description — one test per screen.
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/onboarding/first_area_screens_test.exs`: the three `ON41 ...` tests.
- [x] `CreateNetwork` and `OpenNetwork` without the input store what they store today, and `CreateNetwork` with areas of its own does not add `general` — use case tests.
  - Evidence: `tejente/apps/tejente_networks/test/tejente/networks/first_area_test.exs`: "ON41 CreateNetwork without the input, or with areas of its own, stores what it did", "ON41 OpenNetwork without the input stores no area".
- [x] If the creation fails, neither the network nor the area is left — use case test.
  - Evidence: `tejente/apps/tejente_networks/test/tejente/networks/postgres/first_area_test.exs`: "ON41 a creation that fails leaves neither the network nor the area" and the one of open registration.
- [x] In such a network an administrator proposes and approves a claim in `general` over MCP with the key of the welcome, and with an OAuth connection of `read`, `write` and `decide` — MCP tests.
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/onboarding/first_criterion_test.exs`: "ON41 the key of the welcome proposes and approves in general", "ON41 an OAuth connection of read, write and decide ...".
- [x] A member invited in step 2 (`role:member`) reads that claim and proposes another; they cannot approve it — MCP test.
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/onboarding/first_criterion_test.exs`: "ON41 a member invited in step 2 reads it and proposes another, and cannot approve".
- [x] An administrator who opens `/n/:network` goes to the agent step; when it connects, "Continue" leads to the invitation, and entering the network ends the onboarding — LiveView tests and the journey (ON36).
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/live/welcome_agent_live_test.exs`: "ON28 Continue leads to step 2, and entering the network from it ends the onboarding"; `tejente/apps/tejente_web/test/tejente_web/onboarding/journey_test.exs`: "ON36 create the key, call with it, see it connected, continue, invite and enter"; `tejente/apps/tejente_web/test/tejente_web/live/welcome_live_test.exs`: "ON19 sends the administrator of a new network ...".
- [x] Connecting alone does not end the onboarding; opening `/n/:network` afterwards leads to the invitation — LiveView test, with a used key and with an OAuth connection.
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/live/welcome_agent_live_test.exs`: "ON32 a real MCP call ... and the onboarding goes on", "ON42 with a full key that has been used, to the invitation", "ON42 with an OAuth connection, to the invitation".
- [x] A key created and not yet used, or one of another person or network, does not skip step 1 — LiveView tests.
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/live/welcome_agent_live_test.exs`: "ON42 keys and connections that are not the agent of this person here skip nothing".
- [x] `/n/:network/welcome/agent?key=…` leads to step 1 and goes on waiting for the same key, without showing it — LiveView test.
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/live/welcome_agent_live_test.exs`: "ON28 the old address of this step leads to it and waits for the same key".
- [x] "I will do it later" on either step ends the onboarding; a member and the instance account are refused as today (ON20) — LiveView tests.
  - Evidence: `tejente/apps/tejente_web/test/tejente_web/live/welcome_agent_live_test.exs`: "ON28 \"later\" ends it and enters the network", "ON28 a member, the instance account and a suspended network do not get the page"; `tejente/apps/tejente_web/test/tejente_web/live/welcome_live_test.exs`: "ON27 \"later\" ends the onboarding ...", "ON20 ..." (both steps).
- [x] Every text has its Spanish translation and the accessibility tests pass — i18n and `screens_accessibility_test.exs`.
  - Evidence: `mix gettext.check` ("extracted, merged and translated"); `tejente/apps/tejente_web/test/tejente_web/screens_accessibility_test.exs`: "AX2 its form, what is refused and the links".

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo goes through the welcome of a disposable network, on desktop and on a phone, in English and Spanish, leaving after connecting and coming back.
- Expected result: the agent saves a first criterion without anybody creating an area, and on coming back the page asks for the team.

## Riesgos y límites

- What could break: the wait for the agent after a reload, and the tests that count on the order of the steps.
- `general` can become a mixed bag: the guide of SPRINT-135 says when to suggest splitting it.
- What must not be touched: applied migrations, and the networks that exist.
- Migrations: no. Rolling back leaves the area in the networks already created, as an ordinary one.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-onboarding-and-cases
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-134 to 137, `feat/onboarding-and-cases` to `dev`
- CI: not run
- Review: sprint-reviewer, no blockers; two missing cases of ON42 added in 6bffc95
- Merge (commit): none
- Notes / blockers: local tests ran with --stale; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole. Pending before the merge: Ricardo goes through the welcome by hand.
- Start: 2026-12-27T21:34:03+01:00
- Branch: feat/onboarding-and-cases
- End: 2026-12-27T21:56:08+01:00

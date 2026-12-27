---
id: SPRINT-132
title: "AI credit 2/3: open registration with the visitor's key or a credit of the instance"
slug: registration-with-ai-credit
status: done
priority: 59
created_at: 2026-12-27
depends_on: [SPRINT-131]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [ai, networks, registration, web, legal]
---

# SPRINT-132 — AI credit 2/3: open registration with the visitor's key or a credit of the instance

## Objetivo

The instance account chooses who pays the AI of the networks born from open registration: the visitor with their OpenRouter key, as today, or the instance with a fixed credit. With the credit, a stranger creates a network and uses its AI without an OpenRouter account and without seeing a key step.

## Contexto

Requested by Ricardo on 2026-12-27. Case `case_397935e6-db99-4f8a-a435-14be42033bd2`, planning work
`work_6fe70db7-609a-48cb-94df-591fb6ae8c48`. Code read at `dev` a7a69a0. Specification in custody:
`document_f675f2d7-04ec-471c-b03d-91eda4bc7ea1` (area `sprints`); where it and this file differ, this file rules.

- SPRINT-131 leaves the credit, the monthly cap, the stop and the errors done. This one grants the credit and lets the mode be chosen.
- Open registration: OR1 to OR15, ADR-121 and ADR-122. `OpenNetwork` tests the key outside any transaction and creates everything under the lock of the account and the one of the registration.
- Screens: `RegistrationLive`, `SignUpController` and `SignUpHTML` (steps 1 and 2), `SignUpLive` (3 and 4), `SignUpMailLive` (5) and `Onboarding.sign_up_steps/0`, which names five steps.
- `priv/legal/terms.md`, section 3, says that a network of open registration always uses a key of the visitor.

## Alcance

### Dentro

- **Setting:** `ai_payment` (`visitor_key`, the default, or `instance_credit`) and `ai_credit_usd` (default 1.00, more than 0 and at most 1,000, two decimals) in `Registration` and `networks.registration`, expand only. All the fields are validated in both modes; one that is not valid saves nothing.
- **Page `/admin/settings/registration`**, section "AI payment": the two modes, the credit of each new network, the monthly cap, what the credits spent this month (UTC) and what is left. It says that the change is only for the networks created afterwards, how much the credits of a full instance add up to (maximum of networks x credit) next to the cap, and to review the published legal texts when the mode changes. With the cap reached it says that the calls with credit are stopped and registration is closed because of it.
- **`OpenNetwork`** by mode, read again under the final lock:
  - `visitor_key`: as today, and no credit is stored;
  - `instance_credit`: no key is asked, tested or stored; the network, its administrator, `own_ai_key_required = true`, its credit, its date and the entry of the admin log are stored together or not at all;
  - changed to `visitor_key` meanwhile, with no key tested: `:key_required`, nothing is created and the page goes to the key step and says why;
  - changed to `instance_credit` meanwhile: born with credit, and the key that was typed is not stored.
- **Cap reached:** in mode `instance_credit`, registration behaves as with no room (OR4): the sign-in page does not offer it and the last step refuses. The spend comes through a port whose adapter is in the web; if it cannot be read, it counts as reached. Who already has an account keeps it and finds the network step again when there is room.
- **Sign-up with credit:** four steps, with no "The AI key"; the first says that the network includes a limited AI credit and does not ask for an OpenRouter key; the button of the network step creates it. With `visitor_key` nothing changes.
- **Legal:** the default terms cover both modes: the operator may include a limited AI credit or ask for a key; once spent, going on needs a key of the network. Review the default privacy policy and change it only if it is no longer exact.
- **README:** the two modes, the credit fixed at birth, the monthly cap in UTC, that calls at once may go a little over, the advice of also putting a limit on the OpenRouter key of the instance, and what going back a version does.
- Texts in English and Spanish; `docs/SPEC.md` (OR3, OR4 and OR8 amended, new OR ids: the next free ones) and its index, `docs/CONTEXT_MAP.md` and the ADR of SPRINT-131 completed: it replaces the alternative rejected in ADR-121, "The instance paying the AI of whoever tries".

### Fuera

- The credit on the screens of the network and in `/admin/networks` (SPRINT-133).
- Changing the credit of a network that exists, payments, sample content, CAPTCHA.
- Opening registration in production or creating the demo server.

## Plan de implementación

Tests first in each step.

1. `networks`: migration, `Registration`, `ChangeRegistration`, port of the spend, `CheckRegistration` and `OpenNetwork` by mode.
2. Web: adapter of the port, `OpenRegistration`, the settings page.
3. Web: the sign-up in both modes, with its steps and its messages.
4. Legal, README, gettext and docs; `mix ddd.check_migrations --lock` after the review.

## Decisiones ya tomadas

- Ricardo, 2026-12-27 (specification): two modes, `visitor_key` by default; mode and credit only change the networks created afterwards. His demo will use 100 networks, 15 days, 1,000 MB, 5 invitations a day, 1 USD per network and 100 USD a month: values of the instance, never constants in the code.
- Ricardo, 2026-12-27 (chat): with credit the visitor must not need an OpenRouter account; that is the reason for the mode.
- Ricardo, 2026-12-27 (chat), accepting these recommendations: born with `own_ai_key_required = true`, so that going back a version stops their AI instead of paying it with no limit; registration closes at the cap, only in credit mode; he reviews the screens before the merge.
- Settled while planning, not asked: to a visitor the cap looks the same as no room, and only the instance account reads the reason; the published legal texts are never changed by the server, only the default ones.
- Accepted limit: when a network ends its account is deleted (OR15), so the same e-mail may register again and get another credit. The cap contains it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] An instance updated without touching the setting is in `visitor_key` and the tests of OR1 to OR15 pass unchanged, except for the texts this sprint changes — test run.
- [x] Only the instance account changes mode, credit and cap; zero, negative, text or three decimals are refused and nothing is saved — use case and LiveView tests.
- [x] In `instance_credit` a visitor goes from the e-mail to the welcome with no key step or field, "of 4" in the steps, and a search in that network works, paid with the key of the instance — web test with a fake transport.
- [x] That network has its credit, `own_ai_key_required = true` and no stored key, and no screen says that a key is missing — tests.
- [x] In `visitor_key` a key that is not valid creates nothing, and a valid one creates the network with its key and no credit — tests.
- [x] Changing the mode or the credit does not change the credit of the networks that exist — test.
- [x] With the mode changed between the start and the end, in both directions, the result is the one of the current mode and never a mixture — PostgreSQL tests.
- [x] Two creations at once respect the maximum and one per person in both modes — PostgreSQL tests.
- [x] With the cap reached in `instance_credit`, the sign-in page offers nothing and the last step creates nothing; in `visitor_key` the cap changes nothing; raising it or a new month opens it again — tests.
- [x] The page shows the spend of the month, what is left, the sum of the credits and the notice of the cap reached — LiveView test.
- [x] Default terms and README cover both modes, and every text has its Spanish translation — `legal_test.exs`, the i18n tests and the reviewer.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
MIX_ENV=test mix ddd.check_migrations
```

- By hand, before the merge: in a disposable installation, never the network of Ricardo nor `red-de-pruebas`, Ricardo sets the credit mode with a low cap, signs up with a new e-mail and makes a search; then he lowers the cap under the spend and sees registration close.
- Expected result: no step mentions OpenRouter as something the visitor must have, and the search works.

## Riesgos y límites

- What could break: the sign-up of today. `visitor_key` must keep its five steps and its order: test, lock, create.
- The key a visitor typed must not be in a log, a crash report or the state of the page, in either mode.
- The monthly cap may stop networks that still have credit: 100 networks of 15 days are about 200 a month.
- What must not be touched: one network per person, the maximum, the dates (OR12) and the publication of legal texts.
- Migrations: yes, expand only. Going back a version: registration goes back to asking for a key, and the networks with credit stop their AI until they have their own.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-27T18:05:47+01:00
- Branch: `feat/ai-credit`, one branch for SPRINT-131 to 133 by the user's order
- Worktree: ../tejente-ai-credit
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-131 to 133, `feat/ai-credit` to `dev`
- CI: see the pull request. Local, before it: `mix test --stale` with `TEJENTE_TEST_S3=off`, format, compile with warnings as errors, credo, gettext, boundaries and `ddd.check_migrations`, green before the review; the two files changed after it, run on their own, green too
- Review: independent (sprint-reviewer), no blockers. Two suggestions were applied: the default terms say that the monthly limit ends with the month, and a test pins the credit amount read under the lock
- Merge (commit): see the pull request
- Notes / blockers:
  - Pending, before the merge: the by-hand check of Ricardo, `scripts/verify.sh` as a whole, the S3 tests and `outbox_e2e`. The screens were captured in a browser on 2026-12-27 with one network in each state, in a local installation with no call to OpenRouter.
  - In credit mode the spend of the month is read again while the registration lock is held: one row by its primary key, but on the pool of `knowledge`. With that pool exhausted, sign-ups would queue until its timeout and then be refused as with no room.
  - The amounts take a point, not a comma: "1,000" could be read two ways.
  - If the key fails its test and the mode has changed to credit meanwhile, the network is born with credit.
  - Saving one of the two forms of the registration page drops what was typed and not saved in the other.
- End: 2026-12-27T18:29:20+01:00

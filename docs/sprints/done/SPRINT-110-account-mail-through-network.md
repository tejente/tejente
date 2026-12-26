---
id: SPRINT-110
title: "A person recovers their account through the mail of their only network"
slug: account-mail-through-network
status: done
priority: 26
created_at: 2026-12-23
depends_on: [SPRINT-109]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [mail, accounts, security]
---

# SPRINT-110 — A person recovers their account through the mail of their only network

## Objetivo

A person who belongs to one network recovers their password, signs in with a code and connects Claude or ChatGPT
through the mail of that network, also when the instance has none.

## Contexto

- Case `case_7db406c6-b4e7-44f9-9498-21f8c3968564`, planning work `work_090afa1b-52a7-4b81-9762-8e11760ec413`.
  Code read at `dev` 7d7a1ec. SPRINT-109 brings the mail of a network and its alternative.
- An account is one for all its networks. Whoever runs the mail server of a network can read what goes through it, so
  a recovery link sent there to a person of two networks would open the other one.
- Paths below are under `tejente/apps/tejente_web/lib/tejente_web/`. These messages use the mail of the instance:
  `controllers/password_recovery_controller.ex`, `controllers/login_code_controller.ex`,
  `controllers/oauth/authorize_controller.ex` and the password notice of `live/settings_live.ex`.
- `require_mail.ex` answers 404 to recovery and code when the instance has no mail (PWR1, CL1);
  `controllers/user_html.ex` hides their links; `authorize_controller.ex` answers 503;
  `live/welcome_agent_live.ex` disables Claude and ChatGPT.
- `ListMyNetworks` gives the networks of a user that are not deleted, suspended ones included.
- `TEJENTE_OAUTH_NETWORKS` decides on the server which networks accept Claude and ChatGPT. The installer turns it on
  only when the instance has mail.

## Alcance

### Dentro

- One function decides the mail of a message to an account: the person belongs to exactly one network, suspended ones
  counted, and is not a platform account → as a message of that network (its own, else the one of the instance).
  Anyone else (several networks, none, platform account) → only the one of the instance.
- The four messages above use it. It is asked when the mail is sent, not when the page opens.
- Recovery and sign-in with a code exist, with their links in the sign-in page, when the instance or any active network
  has mail. The page says the same always, and adds that whoever does not receive it should ask who administers their
  network. It tells neither whether the account exists, nor its networks, nor which mail was used, also by the time it
  takes: choosing the mail and sending happen outside the request.
- When there is no mail for that person nothing is sent and the log says so, without address or user.
- Connecting Claude or ChatGPT asks whether the network of the request has mail, its own or the one of the instance.
  For a person in several networks without mail of the instance the page answers the same as always.
- The E-mail page of the network says, when the instance has none, that people of several networks will not recover
  their password by mail, and, when the server does not admit OAuth for the network, that Claude and ChatGPT need
  `TEJENTE_OAUTH_NETWORKS` there.
- Texts in English with their Spanish translation; PWR1, CL1, ON35 and the new requirements in `SPEC.md`, the ADR of
  SPRINT-109 amended, and the README.

### Fuera

- Changing recovery, codes, PINs, their limits or their duration.
- Turning OAuth on from the screen.
- What a network administrator may reset (AUTH15).

## Plan de implementación

1. Tests first: the decision, then each message, then the pages without mail of the instance.
2. The function and the four senders.
3. `RequireMail`, sign-in page, OAuth door and `WelcomeAgentLive`.
4. Notices of the E-mail page, Gettext and docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat): the mail of the network, or the one of the instance when the network has none; if neither
  is configured and a network administrator loses their password, the instance configures its own.
- Ricardo, 2026-12-23, accepting this recommendation: if the mail of the network fails, the one of the instance is used.
- Proposed and part of the design Ricardo approved: what lets a person into their account goes through the mail of a
  network only if they belong to no other; recovery exists when the instance or some network has mail, and never tells
  whether an account exists.
- Settled while planning, not asked: a suspended network counts as one more; the password notice follows the same
  rule; the notices of the E-mail page.
- Settled while implementing (details the sprint leaves open; none changes what it states):
  - The PIN to connect an agent leaves the request too, as the link and the code.
  - The password notice is still sent within its request: the person is signed in and the page says whether it went.
  - A network "has mail" for recovery to exist when it is active and its stored mail has a secret that can be read;
    no server is tried.
  - The page that refuses to connect without mail keeps its sentence.
- Settled after the independent review (asked for by the coordinator):
  - The mail of a suspended network carries no message of an account: it falls back to the one of the instance, so
    that delivery agrees with the pages of recovery, which only count active networks. The network still counts as
    one more.
  - The onboarding disables Claude and ChatGPT, with the reason, for a person no PIN could reach.
  - A send under way when the server stops has 40 seconds; cut short, the log says so.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Without mail of the instance, a person of one network with its own recovers their password, signs in with a code
  and gets the PIN — a web test for each.
- [ ] A person of two networks, a platform account and one without networks never get any of the four messages through
  the mail of a network, also when the one of the instance is missing or fails — a test for each case.
- [ ] A person who joins a second network between asking and sending gets it only through the instance — test.
- [ ] The answer of recovery and of the code is the same, byte for byte but for the tokens of the form, for no account,
  one network, two networks and no mail for them, and the request does not wait for the choice or the sending — tests.
- [ ] Without mail anywhere, recovery and code answer 404 and the links are not shown, as today — the PWR1 and CL1
  tests.
- [ ] When the mail of the network fails, the message goes out by the one of the instance — test.
- [ ] No log holds an address, a link, a code or a PIN — test.
- [ ] `scripts/verify.sh` is green — real output in the PR.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
scripts/verify.sh
```

And by hand, for the person who reviews the PR (screenshots in its description):

- With the instance without mail and a network with its own: recover the password of its only administrator.
- Expected result: the link arrives from the sender of the network and lets them in.

## Riesgos y límites

- Sending a message to the wrong mail opens another network: the decision lives in one place and the reviewer checks
  that no sender of the account avoids it.
- Whoever runs the mail server of a network can enter the accounts that belong only to it. It is a documented limit.
- What must not be touched: tokens, codes, limits and sessions.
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

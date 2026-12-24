---
id: SPRINT-106
title: "The onboarding confirms the administrator's e-mail and sends a real test mail"
slug: onboarding-confirm-email-and-test-mail
status: done
priority: 34
created_at: 2026-12-23
depends_on: [SPRINT-105]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [security, onboarding, mail]
---

# SPRINT-106 — The onboarding confirms the administrator's e-mail and sends a real test mail

## Objetivo

When mail is configured, "Me, with another account" creates the account only after a code sent to that e-mail
is typed, and the system check sends a real mail instead of only reading the configuration.

## Contexto

- Case `case_7d0fcbd4-17e1-49b1-9c0b-40ec2f6bcfcb`, planning work `work_3f477fc6-352a-48aa-84bf-c00e0502724e`.
  Code read at `dev` 61dedbf, not tried in the app.
- Why: passwords of a network's people are recovered by mail (SPRINT-105). An administrator created with a
  mistyped e-mail, or with a mail that does not work, could not recover theirs.
- Paths below are under `tejente/`. Step 3 of the onboarding is a plain request: `SetupController.create/2` →
  `TejenteWeb.Setup.Administrator.create_own/3` (ON14-ON17), form in
  `apps/tejente_web/lib/tejente_web/components/onboarding.ex`. It creates the account at once, with no proof
  that the person reads that e-mail.
- `TejenteWeb.Setup.Checks.check(:mail)` only asks `Mail.enabled?/0`. The checks run when the page opens and on
  "Check again", one at a time per server (`Setup.Runner`).
- To reuse: `SixDigitCode` (generation, hash, 10 minutes, 5 attempts), `RequestLimit` (3 per e-mail and 10 per
  IP and hour) and the shape of `RequestLoginCode` and `VerifyLoginCode`. Their `login_codes` table is not
  valid as it is: a code without an account can never be verified, and a code asked for one thing must not
  serve for the other.
- Requirements that change: ON6, ON14, ON15.

## Alcance

### Dentro

- **Code, with mail configured.** "Me" asks first for the e-mail alone and sends a six-digit code to it. The
  next page asks for the code, the name, the password and the terms, with the e-mail fixed, and offers to send
  another code or change the e-mail. So the password is never kept between two requests.
- The other fields are checked before the code, so a short password does not spend an attempt. The code is
  spent once, right before the account is created.
- The e-mail is checked before sending as today (valid, without an account, not a platform account: ON17). What
  names the administrator is still asked on every request (ON16).
- The server decides whether a code is needed from its configuration, never from what the form says. An account
  is created only for the e-mail the code was sent to.
- Two use cases in `accounts` to ask for and verify the code of an e-mail without an account, with a table of
  their own (expand-only migration). Same duration, attempts and limits as the login code. The code is never in
  an event, a log, an address or a cookie.
- **Without mail** "Me" works as today, with a line that says the e-mail is not confirmed and that it is what
  recovers the password.
- **Test mail.** With mail configured, the check sends one to the e-mail of the instance account. Accepted by the
  provider: the row says to which address it was sent and to look at the inbox. Refused or failed: a warning
  that mail does not work, with the commands to correct it. It does not block, like the missing mail today.
- One test mail per start of the server while it goes well: reloads, tabs and language changes send no more.
  After a failure, "Check again" sends another.
- The checks answer no key, no text of the provider and no detail beyond the reason (ON8).
- Texts in English with their Spanish translation; mails in the language of the page. `SPEC.md` (the
  requirements above and the new ones with the next free ids) and the README if it describes these steps.

### Fuera

- Confirming the e-mail of accounts created from an invitation: they already get the link there.
- Confirming the e-mail of existing accounts or of the instance account.
- SMTP and mail per network.
- "Someone else", beyond what SPRINT-105 changes.

## Plan de implementación

1. Tests first: use cases of the code, then the pages, then the check.
2. `accounts`: migration, repository and the two use cases; update the migrations lock after review.
3. Web: the code mail, `SetupController`, `Administrator.create_own/3` and the two pages of "Me".
4. The test mail in `Setup.Checks` and its row in `SetupLive`.
5. Gettext, `SPEC.md` and README.

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat): "Me, with another account" stays, confirming the e-mail with a code.
- Ricardo, 2026-12-23, accepting this proposal: the onboarding sends a real test mail when mail is configured.
- Ricardo, 2026-12-23: the instance may start without mail.
- Settled while planning, not asked: without mail "Me" works without a code, since none can be sent; the e-mail
  is asked first so that the password is not kept between requests; the test mail goes to the instance account,
  once per start while it goes well; its failure warns and does not block.
- Settled while implementing (details the sprint leaves open; none changes what it states):
  - The two new use cases ask no permission, as those of the sign-in code: the web keeps them to who may create
    networks (ON16), and no permission is added.
  - The limits count the codes made. A request refused for being over them is told so and leaves the codes already
    sent valid, as sending another one does (the sign-in code behaves so).
  - The wrong codes of the onboarding do not count in the sign-in throttle (AUTH18): that is another door.
  - The test mail goes to the instance account that runs the check; with several, to the one that ran it first.
  - The page of the code gives the commands that remove the mail configuration (`config set ... --clear`).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] With mail, "Me" creates no account, member or invitation without the right code, also with a forged request
  that skips the first page or changes the e-mail — controller tests.
- [ ] With the right code the account is created, joins as the only administrator and enters the network, as ON15
  says — controller test and the journey test.
- [ ] A wrong, expired, used or fifth-failed code gets the same refusal, and two simultaneous uses of one code
  create one account — use case tests and a concurrency test on Postgres.
- [ ] A refused name, password or terms spends no attempt — test.
- [ ] The limits per e-mail and per IP hold — use case test.
- [ ] A login code does not confirm an e-mail, and a confirmation code does not sign in — test.
- [ ] The code and the password are in no log, address, cookie or event — test.
- [ ] Without mail, "Me" works as today and shows the notice — controller test.
- [ ] The check sends one mail to the instance account; a second run after a good one sends none; after a failure
  "Check again" sends another — tests with a fake adapter.
- [ ] A failing mail shows a warning with its commands and lets the person continue — LiveView test.
- [ ] `MIX_ENV=test mix ddd.check_migrations` passes and the migration rolls back — real output in the PR.
- [ ] `scripts/verify.sh` is green — real output in the PR.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

And by hand, on a new installation with the console mail adapter, for the person who reviews the PR
(screenshots in its description):

- The system check, "Me" with a wrong code and then the right one; the same without mail.
- Expected result: the new administrator enters the network only with the right code.

## Riesgos y límites

- With mail configured but failing, no code arrives and "Me" cannot go on. The check warns before; the page of
  the code says to correct the mail or remove its configuration and restart. Leaving loses nothing (ON13).
- "Accepted by the provider" is not "received": the text must not promise it arrived.
- What must not be touched: `login_codes`, password recovery and the answers of the public pages.
- Migrations, schema or public API changes: one new table. Going back leaves it unused.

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

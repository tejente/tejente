---
id: SPRINT-107
title: "The instance sends its mail over SMTP, besides Resend"
slug: instance-mail-over-smtp
status: done
priority: 33
created_at: 2026-12-23
depends_on: [SPRINT-106]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [mail, deploy, security]
---

# SPRINT-107 — The instance sends its mail over SMTP, besides Resend

## Objetivo

Whoever installs Tejente can send its mail through their own SMTP server, always over an encrypted connection,
configured on the server as Resend is today.

## Contexto

- Case `case_d3f97862-1374-40fe-9c0a-73299c4e06c0`, planning work `work_d15e5589-ab46-4177-8924-ec8a293dd75f`.
  Code read at `dev` 7d7a1ec. No mail was sent while planning.
- Paths below are under `tejente/`. `apps/tejente_web/lib/tejente_web/mail.ex` is a port with the adapters
  `None`, `Console` and `Resend`; a message is `%{to, subject, text, html}`. `config/runtime.exs` picks the
  adapter from `RESEND_API_KEY`, and requires then `TEJENTE_MAIL_FROM` and `TEJENTE_PUBLIC_URL`.
- `deploy/tejente` treats `RESEND_API_KEY` and `TEJENTE_MAIL_FROM` as a pair in `problems`, `config_set`,
  `oauth_with_mail` and the installation questions. `SHOWN` lists what may be printed; the rest is hidden.
- `TejenteWeb.Setup.Checks` names the missing variables of the mail; SPRINT-106 adds a real test mail there.
- Library read: `mua` 0.2.6 (MIT, no required dependencies, no processes). It verifies the certificate by
  default, but `Mua.easy_send` uses STARTTLS only when the server offers it and otherwise sends user and password
  in clear. Its low-level functions (`connect`, `ehlo`, `starttls`, `auth`, `mail_from`, `rcpt_to`, `data`) let
  us require it. It does not build the message (headers, encoding, text and HTML parts).
- Microsoft 365 turns SMTP with user and password off by default at the end of December 2026; an administrator
  can turn it on again, and the final removal date is to be announced in the second half of 2027
  (https://techcommunity.microsoft.com/blog/exchange/updated-exchange-online-smtp-auth-basic-authentication-deprecation-timeline/4489835).
  Gmail usually needs an app password (https://support.google.com/a/answer/176600).
- Requirements that change: ML1, ON6. ADR-109 describes the installer.

## Alcance

### Dentro

- Adapter `TejenteWeb.Mail.Smtp`, which takes all its settings from the configuration it receives, not from the
  global one: SPRINT-109 calls it with those of a network.
- Encryption is required: TLS from the start on port 465 and STARTTLS on the others. If the server does not offer
  STARTTLS, or its certificate is not valid for its name, nothing is sent, the password included.
- Variables `TEJENTE_SMTP_HOST`, `TEJENTE_SMTP_PORT` (587 by default), `TEJENTE_SMTP_USERNAME` and
  `TEJENTE_SMTP_PASSWORD` (both or neither: some relays authorize by address), `TEJENTE_SMTP_TLS`
  (`tls` or `starttls`; by default from the port), and the existing `TEJENTE_MAIL_FROM` and
  `TEJENTE_PUBLIC_URL`, required.
- The release does not start, naming the variable, when a required one is missing, a value is not valid, or
  Resend and SMTP are both set.
- The message: `From` with name and address, `To`, encoded `Subject`, `Date`, `Message-ID`, and the text and HTML
  parts in UTF-8. A line break in an address, name or subject never adds a header.
- Failures are `{:error, :mail_failed}`, as today, with a reason among a closed list for the log: cannot connect,
  encryption, credentials refused, sender or recipient refused, timeout, other. Never the password, the
  recipient, the content or the text of the server. A total time limit of 15 seconds.
- `deploy/tejente`: the installation asks "Resend, SMTP or none", also from variables when unattended; `config
  set` and the validation know the new ones, refuse the two providers at once and never print the password; with
  SMTP configured, OAuth is turned on as with Resend (`oauth_with_mail`).
- The mail check of the onboarding names both ways when there is none.
- `.env.example` (both), README and ML1: how to configure SMTP, how to change from one to the other, Microsoft
  365 and Gmail.

### Fuera

- Sending with OAuth of Microsoft or Google, servers without encryption, certificates signed by oneself.
- Retries and a queue of mails.
- Mail per network (SPRINT-109, SPRINT-110) and the screen of the instance (SPRINT-108).

## Plan de implementación

1. Tests first, with an SMTP server of test (`:gen_tcp` and `:ssl`, certificates made in the test) that records
   what it receives.
2. The dependency and the adapter: message, connection, required encryption, reasons.
3. `config/runtime.exs`, `.env.example` and the mail check.
4. `deploy/tejente`, `deploy/.env.example` and their tests.
5. README, `SPEC.md` and `DECISIONS.md` (the next free ADR).

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat): the mail of the instance is changed on the server, not from the screen. The
  instance may start without mail.
- Ricardo, 2026-12-23, accepting this recommendation: the connection is always encrypted; servers without it stay
  out.
- Proposed and part of the design Ricardo approved: the installer asks for Resend, SMTP or none; both at once do
  not start.
- Settled while planning, not asked: `mua` with its low-level functions; user and password optional together. If
  `mua` turns out not to run in the shipped image or not to allow this, use `gen_smtp` with encryption required
  and the certificate verified, and say so in the PR.

- Settled while implementing (brain-fra, 2026-12-23). Doubt: `TEJENTE_SMTP_PORT`, `_USERNAME`, `_PASSWORD` or
  `_TLS` set without `TEJENTE_SMTP_HOST`: stop the start, or ignore them and start without mail? Decision: stop,
  naming `TEJENTE_SMTP_HOST`. Why: it is what "a required one is missing" asks, and a half-written configuration
  would otherwise leave the instance silently without mail; easy to relax later. Turning SMTP off means clearing
  every variable set (ADR-115).
- Settled while implementing (narrowest reading, not a product change): `TEJENTE_SMTP_USERNAME` stays hidden in
  `config show` like any other variable not listed as shown; unattended installs deduce the provider from the
  variables given.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The invitation, the recovery and the PIN arrive at the test server, on 465 and with STARTTLS, with subject and
  body in Spanish intact and both parts — adapter and web tests.
- [ ] With a server that does not offer STARTTLS, one with an expired certificate and one with another name, the
  server receives neither user, password nor message — adapter tests that read what it recorded.
- [ ] An address, name or subject with a line break adds no header or recipient — test.
- [ ] No log of any failure holds the password, the recipient, the content or the text of the server — test.
- [ ] A server that accepts and never answers ends in 15 seconds with `mail_failed` — test.
- [ ] Each missing, invalid or contradictory variable stops the start and is named; the configuration with Resend
  of today still starts — runtime configuration tests.
- [ ] Installation, unattended too, `config set`, `config show` and the validation work with SMTP and never print the
  password — `deploy/tejente_test.sh` and `deploy/install_test.sh`.
- [ ] The production image sends a mail to a test server with encryption — CI or the smoke script, real output in
  the PR.
- [ ] `scripts/verify.sh` is green — real output in the PR.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
bash deploy/tejente_test.sh
bash deploy/install_test.sh
scripts/verify.sh
```

And by hand, by the person who reviews the PR: an invitation through a real SMTP account, to see that it arrives
and is not marked as spam. The executor has no real account: say in the PR that it was not tried.

## Riesgos y límites

- A server may accept a mail and lose it later: `:ok` means accepted, not received.
- What could break: installations with Resend. Nothing changes for them; the tests of today stay.
- What must not be touched: secrets and production.
- Migrations, schema or public API changes: no. New dependency: yes.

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

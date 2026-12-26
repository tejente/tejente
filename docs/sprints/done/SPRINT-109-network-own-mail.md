---
id: SPRINT-109
title: "Each network can configure its own mail and sends its messages through it"
slug: network-own-mail
status: done
priority: 27
created_at: 2026-12-23
depends_on: [SPRINT-104, SPRINT-105, SPRINT-107]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [mail, networks, security, web]
---

# SPRINT-109 — Each network can configure its own mail and sends its messages through it

## Objetivo

The administrator of a network configures its SMTP or Resend in Settings > E-mail, and the invitations, notices and
PINs of secrets of that network go out through it, with the mail of the instance as the alternative.

## Contexto

- Case `case_7db406c6-b4e7-44f9-9498-21f8c3968564`, planning work `work_090afa1b-52a7-4b81-9762-8e11760ec413`.
  Code read at `dev` 7d7a1ec. SPRINT-110 does the messages that let a person into their account.
- Paths below are under `tejente/`. `TejenteWeb.Mail` has one configuration for the whole installation. Messages of a
  network are sent from `invitation_link.ex`, `mcp/member.ex`, `document_notifier.ex`, `role_expired_notifier.ex`,
  `controllers/secret_pickup_controller.ex` and `controllers/secret_paste_controller.ex`; `mcp/secret.ex` and
  `live/secrets_live.ex` ask whether there is mail.
- `networks` keeps the settings of a network, with one row each, and `DeleteNetwork` purges them (TN10).
  `Invitations.admin_of/2` is the gate of its administrators.
- Precedent of an encrypted secret:
  `apps/tejente_knowledge/lib/tejente/knowledge/infrastructure/event_subscriptions.ex` (AES-256-GCM, key derived from
  `SECRET_KEY_BASE`). `networks` cannot depend on `knowledge`.
- Precedent of refusing internal addresses: `deps/phantom_mcp/lib/phantom/webhook.ex` (`private?/1`, private to
  that module). A network writes the server here, so without that check it could explore the internal network of
  whoever hosts it.
- SPRINT-104 has the tile "Ajustes de la red" (`/n/:network/settings/network`) in the grid of the network.

## Alcance

### Dentro

- **Grid.** The tile of the settings of the network becomes "Settings" ("Configuraciones") and opens a second grid,
  only for its administrators: General (the page of today, at its address) and E-mail.
- **Storage** in `networks`: one row per network with provider, sender, server, port, encryption, user, the secret
  encrypted and tied to its network, and when and why it last failed. Expand-only migration. It is deleted with the
  network and is not in its export. If the secret cannot be read (`SECRET_KEY_BASE` changed), it counts as a failure
  and the page asks for it again.
- **Use cases** to read (never the secret), save and remove it, for administrators of the network by membership; and
  one for the system actor that gives the web what it needs to send. Each change leaves one entry in the admin log
  with who and what provider, without values.
- **Page** `/n/:network/settings/email`: whether the network uses its own, the one of the instance or none; the form;
  "Test and save", which sends a mail to the administrator's own address and saves only if the server accepts it.
  If it fails nothing changes. The secret is never shown again: left empty it is kept, unless the server, port or user
  changes, and then it is asked for. "Stop using it" goes back to the one of the instance.
- **Limits of what a network may write**: public addresses only and ports 465, 587 and 2525. The name is resolved
  once, every address is checked, and the connection goes to a checked address with the certificate verified for the
  name. `TEJENTE_MAIL_ALLOW_PRIVATE=true` on the server lifts it. The mail of the instance is not limited. At most 10
  tests per network and hour. Failures show a reason among those of SPRINT-107, never text of the server.
- **Sending.** `TejenteWeb.Mail` takes the network of the message: its own mail, else the one of the instance, else
  none. If its own fails, the one of the instance is tried, the failure is kept and the page shows it to the
  administrator until a mail goes out well or it is saved again. Without mail or when both fail, each sender answers
  as today (an invitation shows its link).
- "Is there mail" is asked for the network in all the senders above and in the screens and tools that depend on it.
  An invitation that the instance account makes keeps the rule of SPRINT-105 about its link.
- Texts in English with their Spanish translation; `SPEC.md`, `CONTEXT_MAP.md`, `DECISIONS.md` (the next free ADR),
  `.env.example` and README, with the limit that whoever runs a mail server can read what goes through it.

### Fuera

- Recovery, sign-in code, PIN to connect Claude or ChatGPT and password notice (SPRINT-110).
- Configuring it from an agent (MCP), sending with OAuth of Microsoft or Google, and servers without encryption.
- Telling the instance account that a network has its own mail.

## Plan de implementación

1. Tests first: use cases, encryption, addresses, sending, page.
2. `networks`: migration, domain, repository, encryption port and use cases; purge and export.
3. Web: address check, the choice of mail and its alternative, and the senders one by one.
4. The second grid and the E-mail page.
5. Gettext and docs; migrations lock after review.

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat): each network may configure its SMTP or Resend; otherwise the mail of the instance is
  used; there may be none. A second grid "Configuraciones" with E-mail for the network administrator.
- Ricardo, 2026-12-23, accepting these recommendations: if the mail of the network fails, the one of the instance is
  used and its administrator is told in the E-mail view; always encrypted; no internal server unless the server
  allows it; the instance account does not see whether a network has its own.
- Proposed and part of the design Ricardo approved: only from the web, so that the key does not go through the chat
  of an agent; a good test before saving; the PIN of a secret goes as any message of the network, since it opens
  nothing without the link, which is not in that mail.
- Settled while planning, not asked: the ports, 10 tests per hour, the key derived from `SECRET_KEY_BASE`, and asking
  for the secret again when server or user change, so that a stored password is never sent to another server.
- Settled while implementing (details the sprint leaves open; none changes what it states):
  - A change of provider also asks for the secret again: it is another destination.
  - A suspended network takes no writes of its mail (TN5), as its other settings that refuse them.
  - The admin log uses the existing event `settings.changed` (saved or removed, and the provider), so the MCP
    tool `admin_log` does not change.
  - Every IPv4-in-IPv6 address is refused, NAT64 included; the setting of the server lifts it.
  - An address or port refused while sending is kept as «cannot connect»; in the form it is said as it is.
  - The invitation of the instance account goes by the mail of the network when it has one, and its link stays
    hidden as whenever a mail is configured.
  - The password notice of the account page stays on the mail of the instance, with the other mails of the
    account (SPRINT-110).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] An administrator configures SMTP and Resend; a failed test saves nothing and keeps what there was — LiveView
  tests.
- [ ] The secret is in no answer, log, event, admin log or export, and is stored encrypted; the row of one network
  does not open with the identity of another — tests.
- [ ] A member, an administrator of another network, an agent key and the instance account can neither read nor change
  it — use case and web tests.
- [ ] A change of server, port or user without typing the secret is refused — test.
- [ ] Loopback, private, link-local and IPv4-in-IPv6 addresses, a name that resolves to one of them among others and a
  port out of the list are refused without connecting; with the setting of the server they are accepted — tests.
- [ ] Each sender listed uses the mail of its network, then the one of the instance, then none — one test per sender.
- [ ] When the mail of the network fails the message goes out once by the one of the instance, and the administrator
  sees the failure — tests.
- [ ] Two networks with different mails never mix them, also sending at once — test.
- [ ] Deleting the network deletes the row — `DeleteNetwork` test.
- [ ] No transaction is open while a mail is sent or tested — test or reading by the reviewer.
- [ ] `mcp/no_leak_test.exs` passes and `MIX_ENV=test mix ddd.check_migrations` too — real output in the PR.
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

And by hand, for the person who reviews the PR (screenshots, also at 390 px):

- The two grids; E-mail without configuring, after a failed test and configured.
- With a real account: an invitation that arrives from the sender of the network. The executor has none: say so.

## Riesgos y límites

- A server that accepts the message and then cuts the connection may give a repeated mail when the alternative is
  tried. It is preferred to losing it.
- Changing `SECRET_KEY_BASE` makes the stored secrets unreadable: say it in the README beside the other effects.
- If the sprint grows, stop after the use cases and tell the user: do not leave a page whose mail is not used.
- What must not be touched: the mails that let a person into their account keep using the one of the instance.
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

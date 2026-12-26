---
id: SPRINT-108
title: "The instance account has a grid menu with its settings and the state of its mail"
slug: instance-menu-and-mail-view
status: done
priority: 29
created_at: 2026-12-23
depends_on: [SPRINT-104, SPRINT-105, SPRINT-107]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [web, navigation, mail]
---

# SPRINT-108 — The instance account has a grid menu with its settings and the state of its mail

## Objetivo

The instance account lands on a grid menu, and in Settings > E-mail it sees whether its mail works, sends a test
and copies the commands to change it on the server.

## Contexto

- Case `case_d3f97862-1374-40fe-9c0a-73299c4e06c0`, planning work `work_d15e5589-ab46-4177-8924-ec8a293dd75f`.
  Code read at `dev` 7d7a1ec.
- Paths below are under `tejente/apps/tejente_web/lib/tejente_web/`. Today `Setup` sends the instance account to
  `/admin/networks` (ON4), and `Layouts.access` links to networks, AI costs and "My networks".
- SPRINT-104 builds the grid menu of a network, with its tiles and styles. SPRINT-107 brings SMTP. SPRINT-106 sends a
  test mail in the system check.
- Why it is not edited here: whoever may change the mail of the instance could point it to a server of their own,
  ask for the recovery of a network administrator's password, read the link and enter the network. That is what
  SPRINT-105 closes.
- Requirements that change: ON3, ON4, WB15.

## Alcance

### Dentro

- `/admin`: a grid menu for platform accounts, with the tiles of SPRINT-104, each one only for who may use it:
  Networks (`networks.network.list`), AI costs (`knowledge.ai_cost.read`), Settings (the new permission below) and,
  for who holds `ops.outbox.manage`, the outbox. An account that may use none is sent away.
- Its look follows the canvas screen `MenuInstancia` ("Variante · Menú en cuadrícula del administrador de
  instancia", https://claude.ai/artifact/4DrJ7mgsQrVxjY4wcXpGMj): header with brand · "Instance" and the host of
  the instance (no network selector) · grid icon · section name inside a section · language · avatar with the
  role; group "The instance" with large tiles (Networks, AI costs, Event delivery for the outbox); group "Settings"
  with a medium tile; and below them the line "This account is not a member of any network: it does not read their
  claims or decide in them. Use your member account for that." SPRINT-111 adds the state strip, the notices on the
  tiles and the System check tile.
- `/admin/settings`: a second grid, today with one tile, E-mail.
- `/admin/settings/email`: provider (Resend, SMTP or none), sender and, with SMTP, server and port; whether it is
  configured; "Send a test e-mail" to the address of the account itself, with the result; and the commands of
  `tejente` to set, change or remove it, ready to copy. The values secret or not (user, password, key) are not shown,
  only that they are set. No field changes anything.
- A result says "accepted by the server; look at your inbox", or the reason among those of SPRINT-107 with what to
  check. At most 5 tests per account and hour.
- The page says that networks may have their own mail and that it is not seen from here. It never tells which.
- New permission `ops.mail.read` in `TejenteWeb.Permissions`, given to `instance_admin`; asked when the page opens
  and on every test.
- After signing in, and when the onboarding ends, the instance account goes to `/admin` instead of
  `/admin/networks`. A pending invitation or onboarding still comes first. The header of these pages gets the grid
  icon that returns to `/admin`, as in the networks.
- Texts in English with their Spanish translation; `SPEC.md`, `SPEC_INDEX.md` if needed and README.

### Fuera

- Changing the mail from the screen, or any other setting of the server.
- Redesigning the networks and AI costs screens.
- The mail of the networks (SPRINT-109).

## Plan de implementación

1. Tests first: menu and tiles by permission, landing, the E-mail page and its test.
2. Permission, routes and the two grids, with the components of SPRINT-104.
3. The E-mail page and the limit of tests.
4. Landing addresses and header.
5. Gettext, `SPEC.md` and README.

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat): a view of its own for the instance administrator, with "Configuraciones" in the grid
  and E-mail in a second grid; the mail of the instance is changed on the server.
- Ricardo, 2026-12-23, accepting this recommendation: the instance account does not see whether a network has its
  own mail.
- Discarded: editing it on the screen, for the door described in "Contexto".
- Ricardo, 2026-12-23 (case `case_dfbd03ef-2339-4ae6-b7f2-e7d09f72bc1e`): the menu follows the canvas screen
  `MenuInstancia`; the state strip, notices and system check go in SPRINT-111.
- Settled while planning, not asked: the menu becomes the first page of the instance account; the outbox has a tile
  for who may use it; 5 tests per hour.
- Settled while implementing (brain-fra, 2026-12-23). Doubt: the greeting and the avatar take a name, and a
  platform account has none (names belong to network memberships, which it never has, AUTH21). Decision: what
  comes before the `@` of its e-mail. Why: no migration or field, and easy to change once accounts have a name.
- Settled while implementing (details the sprint leaves open; none changes what it states):
  - The last button of the onboarding leads to the menu of the instance too (ON18 amended), with its new label.
  - `/outbox` takes the header of the instance, as the other pages its tiles lead to.
  - The limit of tests is counted in memory, as the sign-in throttle: no migration; per server.
  - The reasons of SPRINT-107 are used for Resend too: 401 and 403 as refused credentials (the text says to check
    the key and the verified sender), 422 as refused sender or recipient.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The instance account lands on `/admin` after signing in, and on the onboarding or a pending invitation first
  when there is one — setup gate tests.
- [ ] Each tile appears only with its permission, and a member of a network is sent away from the three pages —
  LiveView tests with `instance_admin`, `admin`, `operator` and a member.
- [ ] The E-mail page shows the right state with none, Resend and SMTP, and never the key, the user or the password
  — LiveView tests that search the whole answer.
- [ ] The test goes only to the address of the account, also with a forged event; the sixth in an hour is refused;
  each failure shows its reason without text of the server — LiveView tests.
- [ ] No event of the page changes the configuration, and nothing tells whether a network has its own mail —
  test and reading by the reviewer.
- [ ] The three pages pass the accessibility and contrast tests of the web — `screens_accessibility_test.exs`.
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

And by hand, for the person who reviews the PR (screenshots, also at 390 px):

- The menu, Settings, and E-mail without mail and with the console adapter.
- Expected result: same look as the menu of a network.

## Riesgos y límites

- What could break: tests and links that expect `/admin/networks` as the first page.
- What must not be touched: use cases of the contexts and the grid of the networks, beyond sharing components.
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

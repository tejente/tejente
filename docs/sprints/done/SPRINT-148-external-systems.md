---
id: SPRINT-148
title: External systems of a network, confirmed by PIN and test
slug: external-systems
status: done
priority: 38
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [webhooks, web, security]
---

# SPRINT-148 — External systems of a network, confirmed by PIN and test

## Objetivo

An administrator of a network registers the systems outside Tejente that may receive its cases, one by one, and each one works only after a PIN sent to the administrator's e-mail and a test that the system answers with 200.

## Contexto

Case `case_19d890c2-2ecf-4eb7-8726-df9a9d7ec84c`, planning work `work_1f7fefea-437c-48b0-b903-de4860431231`. Code read at `dev` c1172b7, not run. First of four sprints: 149 sends, 150 lets the system answer, 151 takes the old address off the entities.

- An entity of kind `system` has `webhook_url` and `trusted` (EN5, EN6), hangs from an area, and nothing is ever sent to it. It has no secret and accepts `http`.
- `/n/:network/settings` (`network_config_live.ex`) has three tiles: General, E-mail and AI. `network_mail_live.ex` is the pattern of a test before saving, for administrators by membership only (ADR-118).
- `Tejente.Shared.SixDigitCode` makes the PIN: 10 minutes, 5 attempts, one use. `Secrets.Application.Pins` shows how attempts and requests are limited.
- `TejenteWeb.Mail.Address` refuses addresses that are not public, but it is in the web, limits ports to those of mail, and `knowledge` cannot call it. `Shared.Infrastructure.Http` follows no redirects and verifies TLS, but resolves the name by itself.
- `Infrastructure.EventSubscriptions` encrypts webhook secrets with `event_secret_key` (AES-256-GCM).
- Decisions to respect: ADR-031 (network), ADR-071 (no leak), ADR-104 and ADR-118.

## Alcance

### Dentro

- **External systems**, a module of `knowledge` with its own table: name (unique in the network), address, encrypted secret, areas (all, or a list), state (`pending`, `active`, `disabled`), who registered it and when.
- **Settings > External systems**: a tile, the list with the state of each, and a page to add and change one. Only for administrators by membership; the use cases check it again. An agent key is refused, whatever its permissions.
- **Registering**:
  1. The administrator writes name, address and areas. Tejente shows the signing secret once and sends a PIN to the e-mail of that administrator. The mail names the network, the system and the host of the address.
  2. With the right PIN, Tejente sends a signed test (`type: "test"`, no data of the network) to the address.
  3. Only an answer 200 makes it `active`. Any other leaves it pending, says what came back (status, timeout, certificate, refused address) and lets the test be repeated without another PIN while the address is the same.
- **Changes**: another address goes back to `pending` and asks for PIN and test. While it is confirmed, the previous address goes on. A new secret is shown once and asks for a PIN too; wider areas also do. Name, narrower areas and disabling do not. Enabling a disabled one asks for the test.
- **Signature**: headers with id, time and HMAC-SHA256 of id, time and body, in the format of Standard Webhooks, documented with an example for the receiver.
- **Addresses**: `https` and only when every address of the name is public. The name is resolved once and the connection goes to the checked address, verifying the certificate for the name. No redirects, 10 s, and the body of the answer is neither kept nor shown. `TEJENTE_WEBHOOK_ALLOW_PRIVATE=true` lifts both limits (an automation in the same server, over `http`).
- **Limits**: 20 systems by network; PINs as in `Pins`; 10 tests by system and hour.
- **History** of each system: registered, confirmed, changed, disabled, by whom and when, with no address, secret or PIN.
- Texts in English and Spanish. `docs/SPEC.md` (a new group of R-ids), its index, `docs/CONTEXT_MAP.md`, `docs/GLOSSARY.md`, `../docs/ENVIRONMENT.md` and the next free ADR.

### Fuera

- Sending anything of a case (SPRINT-149) and receiving answers (SPRINT-150).
- Registering a system from an agent, and any MCP tool.
- Moving the address of the entities by itself: nothing uses it, and each system has to be confirmed. SPRINT-151 removes it.

## Plan de implementación

Tests first in each step.

1. Domain: the states of a system and what each change asks for.
2. Table (expand), store in memory and Postgres, with row level security, network deletion and `ecto_entity_purge` inventory.
3. The check of addresses where `knowledge` can use it, and the signed sender behind a port.
4. PIN: use cases, limits, and the mail from the web.
5. Screens, texts, docs and captures.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat): a panel in settings where the administrator of the network registers the systems one by one; a PIN to the e-mail of that administrator, and a test to the external endpoint, which must answer 200; the systems are then available to whoever creates workflows.
- Shown to Ricardo, who did not object: all areas by default with the option to limit them, own secret shown once, `https` and public addresses unless the installation allows others.
- Settled while planning, not asked:
  - The PIN goes before the test, so nobody makes Tejente call an address before confirming.
  - The test asks for exactly 200, as Ricardo said; later deliveries take any 2xx (SPRINT-149).
  - Without mail in the network and the instance nothing can be registered: the page says so and links to E-mail.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A system is `active` only after the right PIN and a 200; a wrong, expired, used or fifth-failed PIN, and an answer 204, 302, 500 or none, leave it `pending` with its reason — use case and LiveView tests. **Evidence:** XS4, XS5 in `external_systems_test.exs` and `external_systems_live_test.exs`.
- [x] No request leaves before the PIN is right — test with a sender that records. **Evidence:** XS4, with a sender that records.
- [x] Changing the address asks for PIN and test again, and the previous one stays until then; a new secret and wider areas ask for a PIN — use case tests. **Evidence:** XS7.
- [x] A member who is not an administrator, one who stopped being it with the page open, and any agent key can do nothing — tests. **Evidence:** XS2, XS6.
- [x] `http`, private, loopback, link-local and mixed answers of the name are refused, and the connection goes to the address that was checked; with the variable they pass — tests with a fake lookup. **Evidence:** XS9 in `external_sender_test.exs`.
- [x] The signature of the documented example verifies with the documented steps — test. **Evidence:** XS8 in `external_sender_test.exs`.
- [x] Secret and PIN are in no log, history, event or later page, and the secret is encrypted in its table — tests. **Evidence:** XS10, XS11, also on Postgres.
- [x] A system of a network is invisible to another, and is deleted with it — store and `rls` tests. **Evidence:** XS12 on Postgres: store, purge and `rls`.
- [x] In `en` and `es`, usable at 390 px and by keyboard — tests, with AX2 passing. **Evidence:** XS13 and `AX2 XS13`; the captures are looked at when the chain closes.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No test calls an address outside the machine.
- By hand, before the merge: Ricardo looks at the captures, desktop and phone, of the list, the form, the PIN, a failed test and an active system.

## Riesgos y límites

- What could break: the settings grid; the check of addresses of the mail, if it moves.
- What must not be touched: the mail limits of ports (ML6), the webhooks of MCP events, the entities.
- Known limit: the test proves that something answers there, not whose it is.
- Migrations: yes, expand only.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-29
- Branch: `feat/external-systems`, one for SPRINT-148 to 151
- Worktree: `../tejente-external-systems`
- Executor agent: sprint-executor (sonnet)
- PR: https://github.com/tejente/tejente/pull/71
- CI: not run
- Review: sprint-reviewer, no blockers; ten suggestions, seven fixed (six commits, read by the orchestrator, not reviewed again), the rest are limits in ADR-141
- Merge (commit): none
- End: 2026-12-29
- Notes / blockers: local checks passed, `mix test --stale` in knowledge (3471) and web in two parts (1097 + 1515). Not run: S3, `outbox_e2e`, `scripts/verify.sh` as a whole. `deploy/tejente_test.sh` does not run with the bash 3.2 of macOS, with or without this change: CI runs it
- Start: 2026-12-29
- Branch: `feat/external-systems`, one for SPRINT-148 to 151
- End: 2026-12-29T11:25:15+01:00

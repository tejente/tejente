---
id: SPRINT-091
title: Request a secret, from the web or through the secret tool
slug: secrets-request-and-mcp-tool
status: done
priority: 39
created_at: 2026-12-22
depends_on: [SPRINT-090]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [secrets, web, mcp, security, audit]
---

# SPRINT-091 — Request a secret, from the web or through the secret tool

## Objetivo

A member, or their agent, asks someone for a secret with a link to paste it; only the requester reads it, signed in. No agent ever sees a secret.

## Contexto

- Case `case_a6aaa1a3-1307-483d-9ca1-25b8839e4f18`, planning work `work_96f2dc0c-f7e6-43d4-85a1-09f8c891acfa`. Code read at `dev` c392be2; read what SPRINT-090 merged.
- MCP tools are one module each in `apps/tejente_web/lib/tejente_web/mcp/definitions/`.
- A new tool goes into `calls/1` of `test/support/no_leak_world.ex` (ADR-071).

## Alcance

### Dentro

- [x] MCP tool `secret` with `request` (subject, e-mail of who must paste, lifetime; answers only the paste link and expiry), `list` (the person's requests and sends: state, subject, dates, recipient; no links, no content) and `cancel`. Its description and help say that secrets are never sent or read through it.
- [x] The same request from the web.
- [x] Public paste page: name, e-mail and network of the requester from the account, the subject marked as written by them, "created by your agent" when it was, the dates.
- [x] With mail, whoever pastes confirms with a PIN sent to the address named in the request (same limits as SPRINT-090). Without mail, no PIN, and the page and the audit say the depositor is not verified.
- [x] One paste per request. The server encrypts it at rest with a key derived from the vault master key with its own context, per network.
- [x] The requester is told (screen and, with mail, e-mail without content or secret link) and reveals it once, signed in, from the web only.
- [x] Audit as in SPRINT-090, plus requested and pasted, the depositor's e-mail and whether it was verified.
- [x] Permissions for API keys, spec, the next free ADR.

### Fuera

- Sending the paste link by e-mail or any channel.
- Any tool action that sends or reads a secret.
- Requests of files; a permanent vault.

## Plan de implementación

1. Tests of the request flow and of the tool; see them fail.
2. Store and use cases.
3. Paste page and requester screens.
4. The tool, help, hints and the no-leak world.
5. Docs.

## Decisiones ya tomadas

User, 2026-12-22:
- A person or their agent may request; the agent receives links but never a secret.
- On requests the server encrypts.
- Whoever pastes confirms with a PIN too.
- Name, e-mail, subject and audit, as in SPRINT-090.

Planner (correct if wrong): the requested secret is collected signed in, by the requester only; the three actions of the tool; Tejente does not send the paste link; no automatic merge.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] An agent requests, a depositor pastes with the PIN, the requester reveals it once in the web — test over HTTP and MCP.
- [x] No answer of the tool, in any action, contains a secret or a way to read one — test.
- [x] Another member and the admin cannot reveal it — test.
- [x] A second paste on the same link is refused; a paste without the right PIN stores nothing — test.
- [x] The stored row has no plaintext; after the reveal or the expiry nothing decryptable remains — test.
- [x] Logs of the exchange contain no plaintext and no link token — test.
- [x] `mcp/no_leak_test.exs` covers the tool.
- [ ] A person opens the paste and reveal screens and approves them — the PR, with screenshots.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

## Riesgos y límites

- Here the server can read the secret: the pages must not say otherwise.
- The paste link lets whoever holds it paste when there is no mail: the screens say so.
- Do not touch production, secrets or deployment configuration.
- Migrations, schema or public API changes: new columns or tables (expand) and a new MCP tool.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers:
- Start: 2026-12-22T18:44:54+01:00
- Branch: sprint/sprint-091-secrets-request-and-mcp-tool
- `auto_merge` changed from false to true: the user, in chat on 2026-12-22 after this sprint was queued, asked for the chain to go on
  "siempre haciendo auto merge". The approval of the screens by a person is still open: screenshots are sent to them.
- Choices of the executor (ADR-104), the narrowest and most reversible in each doubt:
  - A table of its own (`secret_requests`), so an old node never takes a paste link for a pickup link.
  - One lifetime for pasting and reading.
  - Without mail the e-mail of who pastes is optional; when given it is recorded as not verified.
  - A key cancels a waiting request or a pending send, never a pasted request (only the web, so an agent
    cannot destroy a text somebody already gave).
  - `knowledge.secret.read` and `.write` are in no preset and no OAuth scope; a `full` key follows its owner.
  - `request` takes no `requestId`: repeating the answer would mean storing the token of the link.
  - Reveal asks for a human provenance besides the owner's user id.

- Known limit, left out of this sprint: there is no bound on how many requests a person or a key creates.
- Known limit: when reading the screen again keeps failing after a reveal, the client reloads the page and the text shown is gone.
- Orchestrator: PR https://github.com/tejente/tejente/pull/38. First review: one blocker (stored states read back through atoms that may not exist),
  fixed in d444628; second review of 171ab90 and 35aaa0b: no blockers. The whole flow was tried in a browser (request, wrong and right PIN, paste,
  reveal of two requests, audit; desktop and 375 px): neither the text nor the token appeared in the server log or in a dump of the database.
  A person's approval of the screens is still open.
- PR: https://github.com/tejente/tejente/pull/38
- End: 2026-12-22T19:38:29+01:00

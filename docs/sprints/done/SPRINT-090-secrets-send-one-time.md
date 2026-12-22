---
id: SPRINT-090
title: Send a one-time secret, encrypted in the browser
slug: secrets-send-one-time
status: done
priority: 40
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [secrets, web, security, audit]
---

# SPRINT-090 — Send a one-time secret, encrypted in the browser

## Objetivo

A member pastes a secret in the web and gets a link; whoever receives it reads the secret once. The server cannot read it, and there is an audit of the exchange without its content.

## Contexto

- Case `case_a6aaa1a3-1307-483d-9ca1-25b8839e4f18`, planning work `work_96f2dc0c-f7e6-43d4-85a1-09f8c891acfa` (agreed design). Code read at `dev` c392be2.
- `TejenteWeb.SignedLinks` is stateless and puts the token in the path, which `Plug.Telemetry` logs: do not reuse it here.
- Custody is not the place: it names files by their SHA-256, which lets short secrets be guessed.
- A mailed PIN with limits already exists for the OAuth pilot; mail is optional (`TejenteWeb.Mail.enabled?/0`).
- `filter_parameters` is in `config/config.exs`; knowledge tables are scoped by network with RLS.

## Alcance

### Dentro

- [x] Web screen for a member to create a secret: text up to 10 KB, subject (required, up to 200 characters), lifetime (24 h default, at most 7 days) and, when mail is configured, the recipient's e-mail (required).
- [x] The browser encrypts (AES-256-GCM, WebCrypto) before sending. The key and the link token travel after `#` and are never sent in a path or query.
- [x] Public pickup page: shows the sender's name and e-mail taken from the account, the network, the subject marked as written by the sender, and the dates. The secret is revealed only after pressing a button, once; the ciphertext is deleted then.
- [x] With mail: a 6-digit PIN sent to the recipient's e-mail, 10 minutes, 5 attempts, limited per address and per IP. Without mail: the link alone, and both screens say so.
- [x] Used, expired, cancelled and unknown links answer the same.
- [x] Expired secrets are destroyed by a periodic job.
- [x] The sender lists their secrets with state and can cancel a pending one.
- [x] Audit: created, opened, PIN failed, collected, expired, cancelled, with who, agent or web, recipient e-mail, subject and time; never content. Each person sees their own, the network admin all. Kept after the secret is destroyed.
- [x] Spec, the next free ADR, `help` or docs that say "never keep a password in custody" point to this screen; texts with gettext.

### Fuera

- Requesting a secret and the MCP tool (SPRINT-091).
- A permanent vault of secrets; files; several reads.
- Sending the link by e-mail (the server never has the key).

## Plan de implementación

1. Tests of the domain (one read, expiry, cancel, PIN limits, audit); see them fail.
2. Migration and store, scoped by network.
3. Use cases and the expiry job.
4. Public pages and the browser encryption; the member screens.
5. Docs.

## Decisiones ya tomadas

User, 2026-12-22:
- One-time sending only; anyone with the link may collect, once.
- PIN by e-mail; optional only when the installation has no mail.
- The browser encrypts when sending.
- Lifetime 24 h by default, 7 days at most.
- The pages show name, e-mail and subject; there is an audit of secret exchanges.

Planner (correct if wrong): 10 KB and text only, token after `#`, same answer for dead links, no automatic merge.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A secret is read once; a second attempt, an expired one and an unknown one answer the same — test.
- [x] Two simultaneous reveals give the content to exactly one — test.
- [x] The database and the logs of a full exchange contain neither the plaintext, the key nor the link token — test.
- [x] With mail, the ciphertext is not served without the right PIN; after 5 failures that PIN is dead — test.
- [x] Without mail, the exchange works and both screens show the warning — test.
- [x] The pickup page shows the account's name and e-mail even if the subject imitates another — test.
- [x] The audit lists every step without content; a member does not see another's, the admin does; another network sees nothing — test.
- [ ] A person opens both screens in a browser and approves them — the PR, with screenshots.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

And by hand: create a secret, collect it in a private window, try again.

## Riesgos y límites

- Public, unauthenticated pages: CSRF, rate limits, no third-party scripts, `no-store`.
- The page that encrypts is served by the server: a tampered server could capture the secret. State it in the ADR.
- Do not touch production, secrets or deployment configuration.
- Migrations, schema or public API changes: new tables only (expand).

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
- Start: 2026-12-22T17:51:55+01:00
- Branch: sprint/sprint-090-secrets-send-one-time
- `auto_merge` changed from false to true: the user, in chat on 2026-12-22 after this sprint was queued, asked for the chain to go on
  "siempre haciendo auto merge". The approval of the screens by a person is still open: screenshots are sent to them.

Choices of the executor (narrowest and most reversible; ADR-103):

- The module is `secrets` of the knowledge context: RLS, scheduler and purge are already there.
- The network id travels in the link (`/s#<network>.<token>.<key>`), so no table is opened across networks.
- No new permission or capability: a signed-in member uses the screens. Declaring one would offer it to API keys, which
  have no use for it before SPRINT-091.
- 10 PINs per secret in its whole life, besides the limits per address (3 an hour) and per IP (10 an hour), so asking
  again never gives unlimited attempts. The limits are counted per network.
- A link of a sender who left the network, or of a suspended network, answers as a dead link.
- The audit records at most 50 openings per secret, so a public page cannot grow it without end.
- The network skill text ("Never secrets...") is left as it is: it speaks of proposing knowledge, and changing it sends
  a new skill version to every network. The `custody` help now points to the Secrets screen.
- The six-digit code moved to `Tejente.Shared.SixDigitCode`; the accounts module delegates to it.
- Verification (2026-12-22): every step of `scripts/verify.sh` green, run by hand with `TEJENTE_TEST_S3=off` (no S3 server
  on this machine; CI runs those tests).

Fix round 1 (2026-12-22, after review of 9ec9a78):

- The audit is read in pages of 20 with a cursor of time and id, so every line can be reached; the screen has the
  "Show 20 more" of the other lists. The list of sent secrets had no limit, so nothing was cut there.
- The screen keeps the typed secret and gives the button back when encrypting or sending fails, and resets the copy
  label for each new link.
- The subject is also limited to 800 bytes.
- ADR-103 says the proxy must overwrite `x-forwarded-for`.
- Simultaneous reveals and PIN attempts are tested on real Postgres connections.
- A stale CSRF token on the pickup asks to reload, without saying anything about the link.
- A second migration adds the indexes of the audit by time (the first one is not edited).
- PR: https://github.com/tejente/tejente/pull/37
- End: 2026-12-22T18:44:01+01:00

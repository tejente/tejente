---
id: SPRINT-123
title: "Fix: the webhooks of an agent end when its key is revoked or loses the permission"
slug: webhooks-end-with-their-key
status: running
priority: 89
created_at: 2026-12-25
depends_on: [SPRINT-122]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [bug, mcp, webhooks, security]
---

# SPRINT-123 — Fix: the webhooks of an agent end when its key is revoked or loses the permission

## Objetivo

When a key or an OAuth connection is revoked, expires or loses the permission of an event, the webhooks subscribed with it stop, so cutting off an agent also cuts off what it is sent.

## Contexto

Found when planning SPRINT-122 by reading the code at `dev` 5d850ef; not reproduced. Case `case_509ce808-456f-49c7-90c0-4949c9df7bc6`, planning work `work_4815f2a7-3ca5-4a01-806e-36ea0398dd69`. Paths are under `tejente/`.

- A webhook subscription keeps its network and member, not the key that made it (`knowledge.event_subscriptions`, `TejenteWeb.Mcp.WebhookStore`). A delivery rebuilds a session without an actor, and `TejenteWeb.Mcp.Events.key_allowed?/2` then answers true.
- So after a key is revoked, its webhooks go on while the person is a member and sees the area. They live up to 7 days without a refresh, or for ever when the client asked for `ttlMs: null`.
- What leaks is `type`, `area`, the id of the claim, document, handoff or work, and a summary made of type and area. Never the content.
- Removing the member, or taking their access to the area, already ends it.
- The extension says the server should check permissions again and end the subscription with a signed `terminated` message when access is revoked ([SEP-3415](https://modelcontextprotocol.io/seps/3415-events-extension), Authorization).
- To reuse: `TejenteWeb.Listen.key/3` gives the actor a key or an OAuth connection is now, with its current permissions, or `:error` when it no longer stands (MC18). The library asks `authorize_event_subscription` before each read and sends `terminated` when it is refused.
- Decisions to respect: ADR-112 (lease, guarded writes, a database that does not answer is not a refusal), ADR-034 (permissions of a key), ADR-046.

## Alcance

### Dentro

- An expand migration: `knowledge.event_subscriptions` gets the id of the key or connection and the id of its user, both nullable.
- `events/subscribe` writes them, also when it refreshes a subscription that is already there. The last key that subscribed or refreshed is the one that counts.
- Before each read, a delivery asks for the key as it is now. A key that no longer stands, or without the permission of that event, ends the subscription: `terminated` is sent and the row goes.
- If the database does not answer, nothing is posted, the cursor stays and the subscription lives (MC29).
- `docs/SPEC.md` (next free MC id), `docs/SPEC_INDEX.md`, a note in ADR-112 or a new ADR (the next free number), and `docs/FILE_UPLOADS.md` if its text on webhooks changes.

### Fuera

- Rows from before this change, which have no key: they go on as today until their client refreshes them. There is no way to know which key made them.
- A screen or a tool that lists webhook subscriptions.
- Telling the accounts context about subscriptions, or deleting them from the revocation itself.
- The `subscribe` tool and its notices, which are another mechanism.
- Streams already open when the key is revoked: check what happens and write it in the pull request; do not change it here.

## Plan de implementación

1. Tests first, seen red: revoke the key of a live webhook and write an event; the same with an OAuth connection, with a permission taken away and with a key that expires.
2. The migration, and the two columns in `EventSubscriptions` and `WebhookStore`.
3. The refresh. On a live delivery the library writes through `save/2`, which only touches the secret, the cursor and the expiry: the new key must reach both the row and the running delivery.
4. The check in `Events.authorize/3` for deliveries, with the same care for a silent database as `still_visible?/2`.
5. Docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-25: it is done in its own sprint, after the update of the library.
- Settled when planning: the check is made when delivering and not when revoking, so the contexts stay apart and expiry and permissions are covered too. It costs one read by primary key per poll of each webhook (5 s).
- Settled when planning: two agents of one person that ask for the same address, event and arguments share one subscription, as the library derives its id from the person. It follows the last of them that refreshed.
- Settled when planning: old rows are not ended, as that would silence webhooks in use without warning.
- `auto_merge: false`: it touches security and the design of ADR-112.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] After revoking the key, a new event is not posted, the callback gets one signed `terminated` and the row is gone — test.
- [ ] The same with a revoked OAuth connection, an expired key and a key left without the permission of the event — one test each.
- [ ] A key of the same person that did not subscribe is revoked: the webhook goes on — test.
- [ ] Key B refreshes the subscription of key A, on the same server and on another one; revoking A changes nothing and revoking B ends it — tests, with `two_servers.ex` for the second.
- [ ] The accounts database does not answer: nothing is posted, the row stays, and the event arrives once it answers — test.
- [ ] A row without a key is delivered as before, and gets its key at the next refresh — test.
- [ ] `webhooks_two_servers_test.exs` passes with no assertion loosened — review of the diff.
- [ ] The migration only adds nullable columns — `MIX_ENV=test mix ddd.check_migrations`.

## Verificación

```bash
cd tejente
mix test apps/tejente_web/test/tejente_web/mcp
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

## Riesgos y límites

- Ending a good subscription by mistake is worse than ending a bad one a few seconds late: only a clear answer of the database ends it.
- During a rolling update, an old server that refreshes a row does not write the key: the row keeps the one it had until the next refresh on a new server. Say so in the ADR.
- No key, token or secret in logs or crash reports: only ids are stored.
- Migrations, schema or public API changes: one expand migration. To go back, revert the code; the columns may stay.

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
- Start: 2026-12-25T23:41:44+01:00
- Branch: sprint/sprint-123-webhooks-end-with-their-key

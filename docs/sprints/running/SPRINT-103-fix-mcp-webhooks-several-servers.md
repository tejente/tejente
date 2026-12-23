---
id: SPRINT-103
title: "Fix: MCP webhooks are delivered once and obey changes with several servers"
slug: fix-mcp-webhooks-several-servers
status: running
priority: 28
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [bug, mcp, webhooks, scaling]
---

# SPRINT-103 — Fix: MCP webhooks are delivered once and obey changes with several servers

## Objetivo

With several servers on the same database, each MCP webhook subscription is delivered by one of them, and unsubscribing or changing its secret works whichever server gets the call.

## Contexto

- Audit of SPRINT-088 ("State one server keeps to itself", three entries of high severity). Confirmed by reading the code, not reproduced with two servers. Only installations with more than one server are affected.
- `TejenteWeb.Application.restore_webhooks/0` starts in every server the delivery of every stored subscription: the same event is posted once per server.
- `phantom_mcp` (`Event.Webhook`, `Event.Webhook.Delivery`, ref `1de2b8c`) finds the process of a subscription with `Group`, which only sees connected nodes. The servers of Tejente are not connected.
- `events/unsubscribe` on a server without the process deletes the row; the other one keeps delivering and writes the row back when it saves its cursor.
- A new secret given on server B starts a second delivery there; A keeps signing with the old one and can write it back.
- Connecting the nodes is not enough: when the process is on another node, `Delivery.init/1` calls `store.delete/2`, because it expects one store per node. Ours, `TejenteWeb.Mcp.WebhookStore`, is one table shared by all.
- Related: MC7, ADR-105. Test support for two servers: `apps/tejente_web/test/support/two_servers.ex`.

## Alcance

### Dentro

- [ ] One delivering server per subscription at a time. If it stops or dies, another takes over from the saved cursor.
- [ ] `events/unsubscribe` on any server stops the delivery and the row does not come back.
- [ ] A new secret or expiry given on any server is the one used, with the grace period of the library.
- [ ] A late write of a server that no longer has the subscription changes nothing.
- [ ] ADR with the chosen design, SPEC with new R-ids, `docs/FILE_UPLOADS.md` ("Several servers") updated.

### Fuera

- The rest of that audit: LiveViews that do not refresh, limits per server, long polling.
- Exactly-once delivery: after a crash an event may be sent again, with its id.
- A message broker or a new dependency.

## Plan de implementación

1. Reproduce the three failures with two servers and a local receiver, seen red.
2. Write the design as an ADR before the code: which server owns a subscription, how long, and how the others tell it about a change.
3. Ownership and guarded writes in the store.
4. Unsubscribe and refresh from any server; takeover after a death.

## Decisiones ya tomadas

- Coordination goes through PostgreSQL, which the servers already share. They do not need to be connected to each other.
- First option: do it from our store and our side of the router. If the library does not allow it, a change to `phantom_mcp` is proposed in the PR, not made on a fork without asking.
- `auto_merge: false`: the design is reviewed by a person before it goes in.
- With one server nothing changes for the client.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Two servers start with a stored subscription and one event happens: the receiver gets it once — test with two servers.
- [ ] Unsubscribing on the server that does not deliver: no more posts and no row after the next cursor save — test.
- [ ] New secret on the server that does not deliver: the following posts are signed with it and the row keeps it — test.
- [ ] The delivering server is killed: the other goes on from the saved cursor within a stated time and no event is lost — test.
- [ ] With one server the existing tests of `mcp/events_test.exs` pass unchanged.

## Verificación

```bash
cd tejente
scripts/verify.sh
mix test --include outbox_e2e
```

## Riesgos y límites

- The library owns the process of each delivery: the fix may not fit from outside. If so, block the sprint with what is missing.
- An ownership that expires too soon repeats events; one that lasts too long delays the takeover. The ADR gives the numbers.
- The secret stays encrypted in the database and never appears in logs.
- Migrations, schema or public API changes: probably a migration on `knowledge.event_subscriptions`, expand only.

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
- Start: 2026-12-23T18:54:30+01:00
- Branch: sprint/sprint-103-fix-mcp-webhooks-several-servers

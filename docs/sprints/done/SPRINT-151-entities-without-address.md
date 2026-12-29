---
id: SPRINT-151
title: The address and the trust of a system leave the entities
slug: entities-without-address
status: done
priority: 35
created_at: 2026-12-28
depends_on: [SPRINT-148]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [entities, webhooks]
---

# SPRINT-151 — The address and the trust of a system leave the entities

## Objetivo

The address of an external system is in one place, its settings page: an entity no longer asks for an address or a trust that nothing uses.

## Contexto

Case `case_19d890c2-2ecf-4eb7-8726-df9a9d7ec84c`, planning work `work_1f7fefea-437c-48b0-b903-de4860431231`. Code read at `dev` c1172b7, not run. SPRINT-148 brings Settings > External systems.

- An entity of kind `system` has `webhook_url` and `trusted`, changed only with `knowledge.entity.trust` (EN5, EN6, EN10, EN30, EN33, EN34). Nothing was ever sent to that address.
- They are in `entity.ex` (rules of type change and merge), `create.ex`, `update.ex`, `support.ex`, `settings.ex`, the `entity` tool and `entities_live.ex`.
- Entities are stored whole and decoded with `struct!`.

## Alcance

### Dentro

- The page and the form of an entity no longer show or ask for them. A system says that its connection is set in Settings > External systems, with a link only for administrators.
- The `entity` tool no longer returns them. `webhookUrl` and `trusted` in a call are refused saying where it is done now.
- Changing the type of a system, or merging two, no longer depends on the address: EN34 goes.
- The kind `system` stays, with no fields of its own.
- **Data**: the stored values stay unread. The fields of the struct stay too, so that this release and the one before read the same rows.
- `knowledge.entity.trust` gives nothing. It stays declared, so that no stored key fails, and is no longer offered.
- `docs/SPEC.md` (EN5, EN6, EN10, EN30, EN33 and EN34 amended or withdrawn), its index, `help`, texts and the next free ADR.

### Fuera

- Deleting the stored values and the fields: a contract step of a later release.
- Linking an entity with an external system.
- Copying addresses to the new page: each system has to be confirmed by PIN and test.

## Plan de implementación

Tests first in each step.

1. The tests of EN5, EN6, EN30, EN33 and EN34 say the new behaviour.
2. Domain and use cases; then tool and page.
3. Texts and docs.

## Decisiones ya tomadas

- Shown to Ricardo on 2026-12-28 (chat), who did not object: address and trust move to the new page, so they are not in two places.
- Settled while planning, not asked:
  - Nothing is copied, since an address nobody confirmed must not become active.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] No page, tool answer or export for a reader shows an address or a trust of an entity, also one that had them — tests over stored data. **Evidence:** EN30, EN33 in the entity, page and notice tests, and `postgres/entity_connection_test.exs` over stored data. There is no export of entities.
- [x] `entity create` and `update` with either field change nothing and say where it is done — tool tests. **Evidence:** EN6 in the use case and tool tests; the reviewer read that it is refused before anything is read.
- [x] A system with a stored address changes type and merges like any other — use case tests. **Evidence:** EN34 in the use case tests and on Postgres.
- [x] The rest of entities behaves as before: the suites of entities pass, changed only where these R-ids change. **Evidence:** the entity suites pass; the reviewer ran 157 knowledge and 119 web tests of this and its neighbours.
- [x] The release before reads an entity written by this one, and this one reads the old ones — test over the stored data. **Evidence:** `postgres/entity_connection_test.exs` pins the stored fields and reads old values. The release before was not run.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No test calls an address outside the machine.

## Riesgos y límites

- What could break: a client that sends `trusted` or `webhookUrl` gets a refusal.
- What must not be touched: types, links, merge and deletion of entities beyond the two fields.
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-29
- Branch: `feat/external-systems`, one for SPRINT-148 to 151
- Worktree: `../tejente-external-systems`
- Executor agent: sprint-executor (sonnet)
- PR: https://github.com/tejente/tejente/pull/71
- CI: not run
- Review: sprint-reviewer, one pass over the sprint and the joints of the chain: no blockers, four minor points, three fixed in the docs
- Merge (commit): none
- End: 2026-12-29
- Notes / blockers: no migration. The demo of the chain showed the id of a system in notes and histories, an unreadable button and squeezed lists on a phone: fixed after the review (`2e44779`), not reviewed again. Not run: S3, `outbox_e2e`, `:timing`, `scripts/verify.sh` as a whole. Left as it is: an address escaped twice leaves part of its local part
- End: 2026-12-29T15:08:59+01:00

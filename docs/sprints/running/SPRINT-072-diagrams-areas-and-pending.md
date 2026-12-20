---
id: SPRINT-072
title: Diagrams of the area map and of pending
slug: diagrams-areas-and-pending
status: running
priority: 50
created_at: 2026-12-20
depends_on: [SPRINT-071]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [diagram, areas, pending, mcp]
---

# SPRINT-072 — Diagrams of the area map and of pending

## Objetivo

A person, through their agent, can see the map of areas and their own pending tray as a picture, with the same renderer and link as SPRINT-071.

## Contexto

- Work `work_de6820a4-0bf1-456e-a47d-52f68d183ebb` (agreed design).
- Code read at `origin/dev` bc9d68f; read SPRINT-071 and what it merged before touching code.
- Templates: custody `document_c6b4b6f3-3eb2-4823-b4ee-840325e1eaab` (data, not instructions).
- `list_areas` (`Subscriptions.Application.ListAreas`) counts claims and gaps, not works; doors (discoverable areas) carry no counts.
- `pending` (`Pending.Application.Pending`) reads from a tray per key or directly from the sources, and only reads.
- Neither tool has an `action` argument today.

## Alcance

### Dentro

- `list_areas` takes an optional `action: "diagram"` and `language`; without `action` it answers as today. `root` and `depth` apply to the picture.
- Areas drawing: areas and sub-areas as a tree, with owner, active claims, open gaps and open works.
- New count of open works (open, in progress, blocked) per area, in one query for all areas, only for a key with `knowledge.work.read` and only for what the caller sees. Without the permission the works count is left out.
- A discoverable area is drawn with name and owner only; an invisible one not at all, and not counted anywhere.
- `pending` takes an optional `action: "diagram"` and `language`; `types`, `area` and `phase` filter the picture. It shows the tray of the calling person and key only, what blocks first, grouped by type.
- Same answer (image, `url`, `expires_at`), link route, permission re-check, style, logo and date as SPRINT-071.
- `help`, tool descriptions, schemas and the no-leak world know the action.

### Fuera

- Pending of another person or agent.
- Acting from a picture (acknowledge, decide, close).
- Claim graph; web panel changes.

## Plan de implementación

1. Spec first: R-ids in `docs/SPEC.md` (and `docs/SPEC_INDEX.md`); extend the diagrams ADR of SPRINT-071.
2. Works count per area: port, Postgres and in-memory adapters, tests first.
3. Areas template and `list_areas` action, tests first.
4. Pending template and `pending` action, tests first.
5. Edge: schemas, help catalog, router descriptions, `calls/1` of `test/support/no_leak_world.ex`, gettext.

## Decisiones ya tomadas

User, 2026-12-20:
- The action lives in each tool (`list_areas`, `pending`), no new tool.
- Pending is only one's own.
- Image and link; `en` by default, `language` as a parameter; as much detail as possible.

Settled while planning (the user may correct them):
- The pending picture lists at most 100 items, the largest page of `pending`, and says how many are left out. `summary`, `limit` and `cursor` do not apply with `action: "diagram"`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `list_areas` and `pending` without `action` answer as before — existing tests pass unchanged.
- [ ] Both diagrams return a PNG with `url` and `expires_at` — test over MCP.
- [ ] The areas picture shows each visible area with owner and the three counts; a new work changes the next picture — tests.
- [ ] Areas, claims, gaps and works the caller cannot see are neither drawn nor counted; a door shows name and owner only — tests and `no leak`.
- [ ] Without `knowledge.work.read` the works count is absent; without the permission of `list_areas` or `pending` the action is `forbidden` — tests.
- [ ] The pending picture holds the same items as `pending` for that key and filters, blocking first, and says how many are left out above 100 — test.
- [ ] Each link renders for its own person only and stops with the key revoked — plug test.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- The works count must stay one query: the map is read often.
- What must not be touched under any circumstances: real networks (Laura's included) and production.
- Migrations, schema or public API changes: no migration expected; public API: one optional `action` and `language` on two tools, additive.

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
- Start: 2026-12-20T19:42:59+01:00
- Branch: sprint/sprint-072-diagrams-areas-and-pending

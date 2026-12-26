---
id: SPRINT-072
title: Diagrams of the area map and of pending
slug: diagrams-areas-and-pending
status: done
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

- Start: 2026-12-20T19:42:59+01:00
- Branch: sprint/sprint-072-diagrams-areas-and-pending
- Worktree: ../tejente-SPRINT-072
- Executor agent: sprint-executor
- Commits: 5846511 (works count), ed5516c (pictures), 2da830d (credo).
- Verification: `scripts/verify.sh` all green (299 s). tejente_web 1008 + 551, tejente_knowledge 1648, networks 177,
  accounts 186, event_bus 38, shared 23, contracts 1 + 1; 0 failures. An earlier run failed on credo (fixed in
  2da830d) and one stopped before the tests when dropping the verify database timed out; the rerun was green.
- Evidence by criterion (tests in `area_diagram_tools_test.exs`, `outline_test.exs` unless said):
  1. Without `action` as before: DG13 compares both answers; existing tests pass unchanged, except the two no-leak
     adjustments below.
  2. PNG with `url` and `expiresAt` over MCP: DG13.
  3. Owner and the three counts, a new work changes the picture: DG14, DG15; `area_works_count_test.exs`,
     contract `WorkStore count_by_area` (memory and Postgres).
  4. Unseen not drawn nor counted, a door is name and owner: DG14 and `no leak` NL1–NL8.
  5. No works count without `knowledge.work.read`, `forbidden` without the tool's permission: DG15, DG13.
  6. Same items as `pending` with its filters, what blocks first, left out above 100: DG16.
  7. Link per person and filters, stops with the key revoked: DG17.
- Choices made (all reversible):
  - `list_areas` keeps its default `depth` 1 in the picture.
  - An area whose parent is not listed starts its own branch, without naming the parent.
  - The picture also shows the description, suspect claims (when any) and, per pending item, the closing call.
  - A map that does not fit cuts texts and, at the last step, drops descriptions and the areas past the first 90,
    and says so.
  - `Pending` gained the option `views` so the picture's labels follow `language`; the text answer does not change.
  - `language`, and in `pending` `summary`, `limit` and `cursor`, are ignored where they do not apply.
- No-leak test changes: the three map pictures joined `@doors` (a door is drawn, as `list_areas` lists it); NL5
  compares the words of two pending pictures with ids replaced, since the grant notice names a random `areq_` id.
- Known risks: the signed link carries the filters unencrypted (a phase name can be read in the request log);
  area ids are the names drawn; the pictures of `gettext` `es` reuse existing translations ("Handoff de",
  "Work asignado").
- Samples: `tejente/docs/diagrams/{areas,areas-es,pending,pending-es}.png` (invented data).
- PR: https://github.com/tejente/tejente/pull/19
- End: 2026-12-20T20:25:49+01:00

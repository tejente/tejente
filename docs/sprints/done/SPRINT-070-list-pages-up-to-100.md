---
id: SPRINT-070
title: Lists up to 100 per page, with total and nextCursor
slug: list-pages-up-to-100
status: done
priority: 40
created_at: 2026-12-20
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [mcp, pagination]
---

# SPRINT-070 — Lists up to 100 per page, with total and nextCursor

## Objetivo

An agent reads up to 100 items of a list in one call, and always knows how many there are and whether some are left.

## Contexto

- Work `work_495d5cd0-6305-4059-b2e4-21de35995578` (network `muse`): proposal and acceptance. Its cursor for `search` is dropped (see the decisions).
- Most lists stop at 20 or 50; only `skill list` reaches 100. Each cap is set twice: in `apps/tejente_web/lib/tejente_web/mcp/schemas.ex` and in the use case or the tool module.
- Inventory read at `origin/dev` e97d775 (check it again before changing):

| List (tool) | Max today | Missing besides the max |
|---|---|---|
| `work search`, `pending`, `entity`, `pointer`, `access list`, `role list`/`effective`, `workflow` case search, `agent_key list` | 20 | — |
| `admin_log list` | 20 | `total` |
| `list_claims` | 50 | — |
| `custody list` | 50 | `total` over MCP (the use case only gives it with `with_total`) |
| `explore` mode `to_review` | 20 | — |
| `handoff inbox` | 50 | cursor, `total` |
| `list_imports` | 50 | cursor, `total` |

- `min(limit, max)` cuts a request without saying so in `handoffs/application/inbox.ex`, `documents/application/list_documents.ex`, `access_requests/application/list.ex` and `mcp/role.ex`.
- `handoffs/application/pending_handoffs.ex` counts with `limit: 50`, so the number of waiting handoffs stops at 50.
- The web LiveViews call some of these use cases in loops (`claims_live`, `documents_live`, `inbox_live`, `activity_live`).

## Alcance

### Dentro

- Every list of the table accepts `limit` up to 100. It stays optional and each default stays as it is.
- A `limit` over 100 or under 1 is refused with the range in the message, in every list of the table: nothing is cut silently.
- Every list of the table answers `total` (everything that matches, not only the page) and `next_cursor` while there is more.
- Cursor in `handoff inbox` and `list_imports`, with their order as it is today.
- The count of waiting handoffs counts all of them.
- `help`, the tool descriptions, the schemas and the no-leak world follow.

### Fuera

- `search`: no cursor and its maximum stays at 50.
- The other modes of `explore`, `top_claims`, `neighbours`, `paths` and `trace`: they are not lists to walk.
- `skill list` (already at 100) and `member list` (it answers everything).
- A limit configurable per network.
- Making each item of a list shorter.

## Plan de implementación

1. Spec first: new ids or amended ones in `docs/SPEC.md` for each limit and cursor, and the next free ADR if `docs/DECISIONS.md` fixes any of the old caps.
2. Tests first, one list at a time: max 100, refusal over it, default unchanged, `total`, cursor. Each list is one green commit.
3. Cursor of `handoff inbox` and `list_imports`: it holds the sort key of the last item shown, as `work search` does.
4. The count of `pending_handoffs.ex`.
5. Edge: schemas, help catalog, descriptions, `calls/1` of `test/support/no_leak_world.ex`; check the LiveViews that call the changed use cases.

## Decisiones ya tomadas

- Maximum 100, limit always optional, defaults unchanged (work definition).
- `search` gets no cursor: it is an answer ranked by relevance, and paging it could skip or repeat results (Ricardo, 2026-12-20).
- Over the maximum is refused, not cut.
- `member list` stays without pages.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `work search` with `limit: 100` over more than 100 works returns 100 in one call; with `limit: 20` it returns 20 — test in the work search suite.
- [ ] For each list of the table: `limit: 100` is accepted, `101` is refused naming the range, and no `limit` gives the same page size as before — tests of each use case.
- [ ] For each list of the table: walking it with `next_cursor` and no changes in between gives every item once, and `total` equals the number walked; the last page has no `next_cursor` — tests of each use case.
- [ ] With more than 50 handoffs waiting, the count is the real one — test in the handoff suite.
- [ ] Over MCP the schemas publish the new maximum and `help` explains `cursor` where it is new; no leak covers `total` of the lists that gain it — MCP tool tests, `no leak › NL1`.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- A page of 100 works carries 100 full descriptions and can be very large for an agent. It only happens when asked: the defaults do not change.
- A new `total` must count only what the actor sees.
- A handoff that gets a new message between two pages moves to the top of the inbox: it is not repeated further down.
- What must not be touched under any circumstances: real networks and production; tests run on simulation networks.
- Migrations, schema or public API changes: no migration. Public API: higher maximums and new fields are additive; refusing a `limit` that was silently cut before is not.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-20T14:16:35+01:00
- Branch: sprint/sprint-070-list-pages-up-to-100
- Worktree: ../tejente-SPRINT-070
- Executor agent: sprint-executor (Claude Sonnet 5.5)
- PR: pending (orchestrator)
- CI: pending (orchestrator)
- Review: pending (orchestrator)
- Merge (commit): pending (orchestrator)
- End: 2026-12-20T15:53:50+0100 (executor; verify green, 265s)
- Notes / blockers: no blockers. One usage-limit pause, resumed. Spec ids PG1-PG6 and ADR-089. FD5 changes over MCP: `custody list` now answers `total`. `handoff inbox page` added to the grant-trace exemption of NL6 (same read as `handoff inbox`). Network skill core not changed. No migration.
- PR: https://github.com/tejente/tejente/pull/13
- End: 2026-12-20T16:03:23+01:00

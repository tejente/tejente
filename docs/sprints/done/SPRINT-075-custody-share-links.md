---
id: SPRINT-075
title: "Custody: keep and share a link"
slug: custody-share-links
status: done
priority: 50
created_at: 2026-12-20
depends_on: [SPRINT-071]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [custody, mcp]
---

# SPRINT-075 — Custody: keep and share a link

## Objetivo

A person can share a web or application address with somebody else through `custody`, as they share a file.

## Contexto

- Case `case_7a1da47d-3c60-4ca1-91a2-e15e4621eeba`, planning work `work_3d560936-b705-428d-9ff2-45858f1543cf` (agreed design).
- Code read at `origin/dev` 57791be, while SPRINT-071 was running: read what it merged before touching shared files.
- Decided by the user with Muse, 2026-12-20: no `url` tool (it would duplicate visibility, notices and governance of `custody`) and no pointer (that is for what is governed, with a destination entity and approval).
- `custody get` already records the download that takes a document out of `pending` (`documents/application/get_document.ex`).
- `custody` has no description field today.

## Alcance

### Dentro

- `deposit` takes `url` as a third form, instead of `text` or `file`, with `title`, `description` (new), `tags` and `shareWith`; `area` for a new document and `requestId` as always.
- `get` returns the address instead of bytes, and records the download.
- `list`, `share` and `retire` as they are; `list` and `get` say that an item is a link.
- `https`, `http` and application links are admitted; `javascript:`, `data:`, `file:`, `vbscript:`, `blob:`, addresses with user and password, control characters and more than 2000 characters are refused with a clear error.
- The server never requests the address: no title, no favicon, no liveness check.
- Outside `search`; no claims from it: `ingest` of a link's `documentId` is refused.
- The existing documents screen shows a link as plain text, not clickable, with no download button.
- Help, tool description, schema, no-leak world.

### Fuera

- A new tool; a new web screen.
- A collection link to upload from another machine.
- Detecting tokens inside an address (the description says not to keep them).

## Plan de implementación

1. Spec first: new CU ids in `docs/SPEC.md`, the next free ADR.
2. Domain: the address rules as a pure function, tests first.
3. `Deposit` and `GetDocument`; `ingest` refusal.
4. Schema, tool, help, `calls/1` of `test/support/no_leak_world.ex`, documents screen and gettext.

## Decisiones ya tomadas

User, 2026-12-20: all of "Dentro" except what follows.

Settled while planning (the user may correct them):
- A link is a document version marked as a link; the mark is set only by the `url` form, never by a file or its media type.
- A new address for the same document is a new version; the same address in the same area is the same document, as for files.
- The size and file type rules of an area do not apply to links.
- `vbscript:` and `blob:` are refused too.

## Preguntas abiertas

- (ninguna)

### Dudas resueltas por el ejecutor (2026-12-21)

- Where to keep the mark: a `link: true` key in the version map and a `description` field in the document struct,
  both inside the `data` jsonb the Codec already stores whole. Old rows decode with no mark (a file) and
  `description: nil`: **no migration** and no event payload changes. Narrowest and reversible.
- The address is kept in the vault like any content (media type `text/uri-list`, name = the address), so
  retention, shredding, sharing and notices work unchanged. A file with the same bytes is a different document
  (the mark is part of "same content").
- `description` is accepted by every form of `deposit` (not only `url`), at most 2000 characters.
- Only `javascript:`, `data:`, `file:`, `vbscript:`, `blob:` are refused by scheme; every other scheme is an
  application link (`mailto:` included). Spaces are refused with the control characters (no trimming).
- A signed download link or `get` with a stream for a link is refused (`link_not_downloadable`).

## Criterios de aceptación

- [ ] A link shared with another person shows in their `pending` as unread; `get` gives the address and takes it out — test over MCP.
- [ ] Each refused kind of address answers its error and stores nothing — tests.
- [ ] A file sent with the media type of a link is kept as a file — test.
- [ ] Who cannot see the document gets `not_found`; `no leak` covers the new form — tests.
- [ ] `search` and `ingest` never use it — tests.
- [ ] The documents screen shows it as text — test; `mix gettext.check` passes.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

## Riesgos y límites

- An address shared by somebody else is data: the answer keeps the instruction not to follow it.
- What must not be touched under any circumstances: real networks and production.
- Migrations, schema or public API changes: a column only if the version needs it (expand only); public API: two new `deposit` arguments.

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
- Start: 2026-12-21T20:53:03+01:00
- Branch: sprint/sprint-075-custody-share-links
- PR: https://github.com/tejente/tejente/pull/23
- End: 2026-12-21T21:06:32+01:00

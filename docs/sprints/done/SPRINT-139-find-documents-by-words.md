---
id: SPRINT-139
title: Agents find a document by the words of its title, name, description or tags
slug: find-documents-by-words
status: done
priority: 47
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [custody, mcp, web]
---

# SPRINT-139 — Agents find a document by the words of its title, name, description or tags

## Objetivo

An agent finds a kept document by the words somebody wrote about it, instead of reading the whole list. The web finds the same ones.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_97b51d3d-bf67-4993-af3a-9b39a7339b5a`, planning
work `work_1e191a63-9146-46f1-a87c-ec98a6815f69`. Code read at `dev` 60df3c9.

- **The search exists**: `Documents.Application.ListDocuments` takes `keywords` (title, tags and name of the latest version, ignoring case and accents). The Documents screen uses it (FD2); the `custody` tool does not offer it, so `custody list` refuses the field.
- It does not look at `description`, which says what the document is for (CU26).
- `Words.normalize` turns punctuation into a space: a keyword with only signs is found in almost every document.
- Each keyword is looked for as it comes: "2026 tarifas" as one keyword does not find "Tarifas 2026".
- **Without `sort`, the cursor is the id of the last document shown** and `after_cursor/2` answers an empty page when that document is no longer in the list, as if there were no more. `sort: :recent` has the same order and a cursor with the sort key, without that fault. `custody list` uses the first one (FD5).
- In `custody`, `text` is the content of a file. `list_claims` already has `keywords`: up to 10 of up to 50 characters.
- Previous decisions to respect: ADR-043 (custody never reads what it keeps), ADR-071 (no leak), ADR-089 (pages).

## Alcance

### Dentro

- **`custody list` takes `keywords`**, with the limits of `list_claims`. Every word must appear, in any order, in the title, the name of the latest version, the description or the tags. It combines with the other filters; `total` and the pages follow what matches.
- **The description counts** also in the Documents screen, whose placeholder says so.
- **Keywords without a letter or a number** are refused over MCP (`invalid_input`). On the screen they filter nothing, as an empty box.
- **Nothing found with `keywords`**: the answer adds a `guidance` that only what was written about the documents was compared, not their content, and that `search` looks into what was ingested.
- **`custody list` pages with the cursor of `:recent`**: a document retired, or no longer visible, between two pages cuts nothing.
- Texts in English and Spanish; tool description, schema and `help`; `calls/1` of the no-leak battery. `docs/SPEC.md` (the next free CU id; FD2 and FD5 amended) and its index.

### Fuera

- Looking inside the files, by meaning or with spelling mistakes.
- Retired documents and the names of earlier versions.
- A new action `custody search`.
- Offering agents the other filters and orders of the screen.
- Moving the filters of the documents to the database.

## Plan de implementación

Tests first in each step.

1. The words of the use case: split, all of them, with the description, and those with nothing to look for.
2. The field in the tool, the refusal, the guidance and the help.
3. The cursor of `custody list`.
4. The placeholder of the screen, the no-leak calls and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the recommendations: a filter of `list` named `keywords`; all the words; the web looks at the description too; only active documents and their latest version; the answer with nothing found says that the files were not read; the cut of the pages is fixed here; it merges by itself when CI passes.
- Settled while planning, not asked:
  - A word is found inside a longer one ("tarifa" finds "tarifas"), as in `work search` and on the screen today.
  - A keyword with several words is split into them.
  - The guidance never says whether there are documents the reader cannot see.
  - A cursor of the old form, held during the deploy, is refused as any invalid cursor: the agent starts the list again.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A document is found by a word of its title, name, description or tags, with other case or accents, and by words spread over them in any order; it is not found when one is missing — use case tests.
- [x] `keywords` combines with `area`, `tag`, `since` and `sharedWithMe`, and `total` and the pages follow the result — MCP test.
- [x] A document the reader cannot see changes neither the list, the total nor the guidance — tests and the no-leak battery.
- [x] Neither a retired document nor the name of an earlier version is found — test.
- [x] Keywords with only signs, more than 10 or longer than 50 characters are refused over MCP with a message that says why — MCP test.
- [x] With nothing found there is a guidance; with something found, or without `keywords`, there is none — MCP test.
- [x] Retiring the last document shown between two pages of `custody list` hides none of the rest — MCP test.
- [x] Without `keywords`, `custody list` gives the same documents in the same order as before — the present tests of the tool.
- [x] The screen finds a document by its description, in `en` and `es` — LiveView test.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: the pages of `custody list` for an agent that keeps a cursor through the deploy.
- What must not be touched: who sees a document, and the bytes of the files, which are never read here.
- As today, the documents of the network are loaded to filter them: with many thousands it would be slow.
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer, no blockers; four lesser findings fixed in 6899cf7, 87047ae, d2347c8 and a5e9916
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole. The related documents of Explorar do not look at the description, as before.
- Start: 2026-12-28T11:50:14+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T12:21:51+01:00

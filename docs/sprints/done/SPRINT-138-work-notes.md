---
id: SPRINT-138
title: Notes on a work, without rewriting its description
slug: work-notes
status: done
priority: 48
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [work, mcp, web]
---

# SPRINT-138 — Notes on a work, without rewriting its description

## Objetivo

Whoever carries a work leaves notes on how it goes, and whoever takes it next reads them. The description and the acceptance criterion stay as they were asked. Two agents that write at once lose nothing.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_055b5752-b502-42c7-9f75-3fd7b69cf78f`, planning
work `work_9e500676-8159-4b8f-9a36-ede40479f8c7`. Code read at `dev` 60df3c9.

- The only way to add something to a work is `work update` with `description`, which replaces the whole text (`Work.edit/4`).
- The history of a work says who changed what, and takes no free text. It does not name the agent of the change.
- **`Work.Application.Update` drops a `reason` that comes without a change of state**, and answers as if all went well: only `move/5` uses it.
- `EctoWorkStore` keeps the struct in `data` and `Codec.decode` uses `struct!`: an earlier release cannot load a work with a field it does not know. That is why `Work.detached_fields/0` exists. Lists and searches load the whole `data` of each work.
- In the `work` tool, `text` is the filter of `search`, with at most 200 characters: the text of a note needs its own field.
- `Work.renew/3` moves the lease of the holder forward and does nothing for anybody else or after the lease. Editing the text of a work another key holds is allowed (WK20).
- The page of a work refreshes when the network changes: an insert in `knowledge.events` is what tells it.
- A type that `Shared.Application.Routing` does not list reaches neither the subscriptions nor the feed `knowledge.work`.
- Previous decisions to respect: ADR-071 (no leak), ADR-079 (lease), ADR-088, and WK1 to WK23.

## Alcance

### Dentro

- **`work note`** (`requestId`, `id`, `note`): adds a note of 1 to 2,000 characters with its id, author, agent (the name of the key; none from the web) and date. Only who may change the work: author, assignees and owner of the area. Allowed while another agent holds the work, which keeps it. A note of the holder renews the lease. A closed work takes none, and the refusal says why.
- **`work get`** adds `notes`, newest first, with their total and `nextCursor`: 10 by default, up to 100 with `limit`, the next page with `cursor`. `work search` gives none.
- **`work note-remove`** (`requestId`, `id`, `noteId`): the author of the note or the owner of the area takes it off, also in a closed work. The text is deleted. The note stays in its place with who wrote it and when, and who removed it and when.
- **Limits**: 200 notes per work, removed ones included; the refusal says the limit.
- **Forbidden data** of the area is refused in a note, as in the description (WK12).
- **`work update` with a `reason` and nothing to change** is refused (`invalid_input`), pointing to `work note`.
- **The page of a work** has a section "Notes": the notes with author, agent and date, a box to write one, "show older" and a button to remove, each only for who may use it. It refreshes by itself.
- Texts in English and Spanish; tool description, schema and `help`; `calls/1` of the no-leak battery. `docs/SPEC.md` (the next free WK ids, WK2 amended), its index, `docs/CONTEXT_MAP.md` and the next free ADR.

### Fuera

- Answers, mentions, attachments and editing a note.
- Mails, handoffs, `pending`, subscriptions or MCP events for a note.
- Finding a work by the text of its notes.
- Two agents that rewrite the description at once: the last one still wins.
- Changing the skills that write `Sprint:` lines in the description of a work.

## Plan de implementación

Tests first in each step.

1. A table for the notes, in the schema of the context, with row level security and in the lists of tenant tables, so that they go with their network. Its store, with the contract suite for memory and Postgres.
2. Domain and use cases: add and remove, with the checks repeated under the lock of the area. An event for each, without the text, so that the page refreshes.
3. `work get` with the notes and its pages.
4. The refusal of an `update` that only brings a reason.
5. The MCP tool: schema, help, permissions and the no-leak calls.
6. The section of the page, and the docs. Captures of the page for the pull request.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the recommendations: who may change a work writes notes; also while another agent holds it; the holder's note renews the lease; notes are not edited, and their author or the owner of the area may remove them; none is added to a closed work, but one can be removed; nobody is told, and the web shows, writes and removes them; an `update` with only a reason is refused; a person reviews before merging.
- Settled while planning, not asked:
  - The notes live in their own table, never inside the stored work nor in its history.
  - `note` adds, `get` reads (`knowledge.work.read`), `note` and `note-remove` need `knowledge.work.write`.
  - Only who may change the work sees the box; everybody who sees the work reads its notes.
  - A note does not change `updated_at` of the work nor its state.
  - The text of a note is data written by somebody: the help says so, as for handoffs.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Two notes written at once are both kept, and the description, criterion and state do not change — use case test and Postgres test with two transactions.
- [x] Author, assignee and owner of the area write; who only sees the area gets `forbidden`; who does not see it gets the same `not_found` as for a missing work — tests and the no-leak battery.
- [x] A note while another key holds the work is kept and the holder stays; one of the holder moves the expiry; one after the lease does not take the work again — tests.
- [x] A note that arrives while the work is being closed is either before the closing or refused — test.
- [x] The pages of `get` give every note once, newest first, also when one is added between two pages — store contract test.
- [x] After removing a note its text is in no table of the network, and the answer keeps who and when; repeating the call changes nothing; an assignee who did not write it gets `forbidden` — Postgres test.
- [x] The same `requestId` does not add a second note — test.
- [x] Empty, too long, with forbidden data, or over 200: each is refused with its own message — tests.
- [x] `update` with only a `reason` is refused and names `work note`; with a change of state it works as today — tests.
- [x] Deleting a network deletes its notes, and one network never reads those of another — tests of deletion and row level security.
- [x] The page writes, shows older ones, removes, and shows a new note of an agent without reloading; on a suspended network it is read only; in `en` and `es` — LiveView tests; accessibility test AX2 passes.
- [x] A work stored before this sprint loads with no notes, and an earlier release loads a work that has them — store test and `mix ddd.check_migrations`.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo looks at the captures of the page of a work, desktop and phone, with no notes, with several and with a removed one.
- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: `work get`, which every agent that works with cases reads; its other fields must not change.
- An agent that today sends an `update` with only a reason will get an error instead of a silent loss.
- What must not be touched: the lease rules, the routes of a blocked phase and the closing of a phase.
- Migrations: yes, expand only: one new table.
- A removed text may remain in the backups of the database until they expire.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer, one blocker (a reason with an unchanged state was still lost), fixed in ca9dae3 and read by the orchestrator
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole. An update with a reason that changes nothing is refused, also for the key that holds the work. During a rolling deploy, an old node that deletes a network leaves its notes. Pending before the merge: Ricardo looks at the captures of the page of a work.
- Start: 2026-12-28T11:01:31+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T11:50:14+01:00

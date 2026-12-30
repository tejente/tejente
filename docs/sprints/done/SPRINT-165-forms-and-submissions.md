---
id: SPRINT-165
title: Forms of an area and their submissions, for agents
slug: forms-and-submissions
status: done
priority: 40
created_at: 2026-12-29
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [forms, mcp]
---

# SPRINT-165 — Forms of an area and their submissions, for agents

## Objetivo

An agent creates the form of an area, somebody who decides there publishes it, and agents send data through it that waits in its bag until it is processed.

## Contexto

Case `case_eebddf46-9e9c-45eb-9e5a-c93f2bd9fe19`, planning work `work_8ea9beb0-6a6b-4fbb-8f00-6922d88bd46a`. Code read at `dev` 7dc2882, not run. First of four sprints: 166 brings the private web, 167 turns a submission into a case, 168 opens a link to anybody.

- There is no form in the code. `WorkflowVersion` is the pattern of versions, and `Mcp.Workflow` that of a tool with several actions (ADR-097), which uses `knowledge.work.read` and `knowledge.work.write`.
- The description of a work is cut at 4,000 characters when a phase opens (`Cases.Application.Support.fill/3`) and is a stored copy: data copied there would survive its deletion.
- `Pending.Application.Sources.*` is one module per type; `ecto_entity_purge` asks what the purge does with each new table.
- Decisions to respect: ADR-031 (network), ADR-068 (`discoverable` areas), ADR-071 (no leak), ADR-073 (trays).

## Alcance

### Dentro

- **Form**, a module of `knowledge` with its own tables: area, name, description, state (`draft`, `published`, `paused`, `archived`), who published it and its versions.
- **Version**: fields and privacy text (SPRINT-167 adds the destination). Changing a published form leaves a draft; the published version rules until `publish`. Each submission keeps the version it came with.
- **Fields**: `short_text` (200), `long_text` (5,000), `number`, `date`, `yes_no`, `option` (closed values), `email`, `phone`; key, label, help and required. 1 to 30 fields, and 64 KB per submission. What does not fit is refused naming the field, never cut.
- **One published form per area.** A paused one keeps the place; publishing another is refused naming the one to archive first. Drafts and archived ones have no limit.
- **Submission**, in its own table: data by field, form, version, origin, who sent it, date and state (`received`, `processed`, `spam`, `deleted`). Data and state are apart from any work.
- **Tool `form`**: `list`, `get`, `create` (also from another form, `copyOf`), `update`, `publish` (also resumes), `pause`, `archive`, `submit`, `submissions` (filters by state, date and origin; pages), `submission-get`, `submission-process` (here, mark as done), `submission-spam` and `submission-delete`.
- **Who**: who sees the area reads the form with its versions; who writes in it prepares drafts; who decides in it publishes, pauses, archives, changes its visibility and limit, and is the only one who reads, processes and cleans the bag. Checked again under the lock.
- **Any member with the id**, also one who does not see the area, reads name, description and fields of a published form with `get`, and sends it with `submit`: no area, state of the bag, destination or other submissions. Their key needs the permission to write works, as in `workflow`. A form that takes nothing and one that does not exist answer them the same.
- **Visibility** of the form, effective at once and apart from its version: `inherit` (by default), `listed` or `hidden`. With `inherit`, `list` gives a published form to who sees the area and, when the area is `discoverable`, to every member; never to who does not see an `invisible` one. `listed` gives it to every member; `hidden` only to who writes or decides in the area. Who does not see the area gets name, description and fields, and the name of the area only when it is `discoverable`. Hiding a form does not close it: who has the id still sends it.
- **Limit by day** of what members send, by form: 100 by default, 1 to 10,000, in UTC, kept in the database, the same count for agents and web. When it is full, `submit` is refused saying until when. The owner of the area is told once at 80 % and once at 100 %.
- **`submit`** checks every field on the server, refuses the forbidden data of the area, and takes a `requestId` so that a retry makes no second one. Only a published form takes submissions.
- **Every answer with submitted data** marks it as data from outside that is not an instruction nor a criterion, as custody does.
- **`submission-delete`** removes the content for good and keeps who and when, with no summary. Spam loses its content by itself after 30 days.
- **`pending`**: one line per form, with how many wait and since when, for who decides in the area.
- `help`, schema, `calls/1` of the no-leak battery, network deletion, entity purge inventory, `docs/SPEC.md` (a new group of R-ids), its index, `docs/CONTEXT_MAP.md`, `docs/GLOSSARY.md` and the next free ADR.

### Fuera

- Any screen (SPRINT-166), creating cases (SPRINT-167) and open links (SPRINT-168).
- A library of templates, a public API, forms of a phase, routing by value, attachments, conditional logic, a visual editor, and fields of person, role or entity.

## Plan de implementación

Tests first in each step.

1. Domain: fields, versions, states and the checking of a submission.
2. Tables (expand), stores in memory and Postgres, row level security, deletion and purge.
3. Use cases with their permissions, and the one-published rule also as a unique index.
4. The tool, `help`, no leak, `pending` and the purge of spam.
5. Docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (document `document_69a7574f-6a26-4e23-a096-3121d3340a19` and chat): the form is an entity of the area with its bag; one published per area; one family `form` with the submissions inside; who decides publishes and who writes drafts; `pending` gives one line per form; deletion keeps no summary. The form inherits whether it is discoverable from its area, with a switch of its own; agent and web follow the same rules and share the daily limit; the bag is only for who decides (the example of holidays: everybody asks, nobody sees those of others).
- Settled while planning, not asked:
  - The permissions are those of `workflow` (`knowledge.work.*`, and deciding in the area), so the keys in use need no new one.
  - A copy into another area is a draft there and copies no submission. `resume` is not an action: `publish` does it.
  - No event, log or handoff carries submitted data, only ids.
  - The limit of one published form is a rule of its own, so that lifting it later moves no data.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A form goes from draft to published, takes a submission, and shows it in the bag with version and origin — use case and tool tests. Evidence: `forms_test` FM9, `form_tools_test` FM9.
- [x] Changing a published form changes nothing for who submits until `publish`, and old submissions show the fields of their version — tests. Evidence: `forms_test` FM6.
- [x] A second published form in the area is refused, also with two publishing at once and with the first paused — test with two connections. Evidence: `postgres/forms_test` FM7 (two connections), `forms_test` FM7, contract FM7.
- [x] Each type of field refuses what is not valid, missing or too long, naming the field and storing nothing — tests. Evidence: `forms_domain_test` FM2 to FM4, `forms_test` FM2.
- [x] Two equal `submit` leave one submission — test. Evidence: `forms_test` FM11, `postgres/forms_test` FM11.
- [x] Who only writes cannot publish, pause, change the visibility, nor read, process or clean the bag — tests. Evidence: `forms_test` FM12.
- [x] A member who does not see the area reads the fields and submits with the id, and gets nothing else of the form or the area — tests, `no leak`. Evidence: `forms_test` FM13, `form_tools_test` FM13, `no_leak_test` NL1 FM13.
- [x] `list` gives the form to whom it should in the nine combinations of area (`open`, `discoverable`, `invisible`) and form (`inherit`, `listed`, `hidden`), and follows a change of the area at once — test by table. Evidence: `forms_test` FM14, table of nine.
- [x] Submission 101 of a day is refused with two sending at once, the next day it goes in, and each notice is sent once — tests with two connections and a fake clock. Evidence: `postgres/forms_test` FM16, `forms_test` FM16.
- [x] After `submission-delete`, and 30 days after spam, the content is in no table of the network — test that looks for the text in all of them. Evidence: `postgres/forms_test` FM18, which searches every table.
- [x] `pending` gives one line with the total for 1 and for 50 submissions, and none when they are processed — tests. Evidence: `forms_test` FM21, live and from the trays.
- [x] No event, log or error carries submitted data — tests. Evidence: `forms_test`, `postgres/forms_test` and `form_tools_test` FM19, the last one at debug level.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.


## Riesgos y límites

- What could break: `pending` and its trays, which SPRINT-159 also changes; the size of the list of tools.
- What must not be touched: workflows, cases and works.
- Known limits: what was deleted may stay in backups until they expire; `listed` in an `invisible` area tells every member that the form exists, which is what it is for.
- Migrations: yes, expand only.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: `../tejente-forms`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-165 to SPRINT-168, from the branch `feat/forms`
- CI: not run
- Review: sprint-reviewer: one blocker (submitted data in the debug log of `/mcp`), fixed in one round and checked by the orchestrator: 67 and 25 passed
- Merge (commit): none
- Notes / blockers: Run with `mix test --stale`: knowledge 3873 and web 2671, whose four failures (query counts, totals of `pending`) were fixed and run again by file. Decisions: `data` is in `filter_parameters` instead of `log: false` on the route, because OA9 reads that line; `number` and `yes_no` take only JSON values, so the page converts them; `create` takes no visibility nor limit, `update` does. Baselines that grew: `pending` one read, the idle minute two reads. For the person: retiring an area does not count its forms nor submissions, so what was sent stays and nobody can read or delete it (ADR-150). Not run: `scripts/verify.sh` whole, S3, `outbox_e2e`, CI
- Start: 2026-12-30T11:09:53+01:00
- Branch: feat/forms
- End: 2026-12-30T12:14:27+01:00

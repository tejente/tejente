---
id: SPRINT-179
title: "The package of a network: its format and what travels"
slug: network-package-format
status: running
priority: 60
created_at: 2027-01-01
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [export, import, format]
---

# SPRINT-179 — The package of a network: its format and what travels

## Objetivo

The repo has one definition of the file a network is exported to, and every table of a network is declared as travelling, rebuilt or left out. Nobody sees anything new yet.

## Contexto

- Case `case_8c3eaae4-4838-44b3-a857-7133e29a5717`, planning work `work_afe020d9-25d2-437b-a8d1-f1fdff3cc985` (the agreed design), note `document_66716c47-a3c3-421d-99ca-832a7cd34275` of the network muse-ricardo.
- Code read at `dev` 937c5b9b.
- Chain: SPRINT-179 format, 180 export, 181 import, 182 members and screens, 183 password, old formats and guide.
- Read ADR-031, ADR-032, ADR-092 and ADR-119, TN1-TN14, and `shared/infrastructure/tenant_guard.ex` (`tables/0`).
- `ExportNetwork` (`network.json`: areas and members, no claims) is another thing and keeps its meaning.
- The tables of content read while planning have the network in their key, so ids are kept. Check it for every table that travels.
- `:zip` of the OTP of the image (27.3.4.12, `Dockerfile`) has Zip64, read in the source of 27.3.4.13; 27.0.1 does not. It was not checked that it writes or reads an entry without holding it in memory.

## Alcance

### Dentro

- Package: `manifest.json` (format version, Tejente version, network id and name, date, count of each collection, size and sha256 of every other entry), `data/<collection>.jsonl` (one object per line) and `files/<sha256>` (each content once).
- The format version is an integer of its own, starting at 1, apart from the version of Tejente.
- A classification of every tenant table of `knowledge` and every table of `networks`, each with its reason: travels, rebuilt, left out. For a table that travels, the columns that do.
- Left out: secrets and their pins, audit and requests; API keys, OAuth, sessions; AI keys, credit and budgets; mail settings; invitations; idempotency; the MCP event webhooks an agent subscribed with its key (ADR-124); the queue and log of the mail of follows; AI usage and the log of questions; leases, uploads and vault records; skill installs; open form links and day counters; expiry, limits and origin of the demo; external signing secrets, pins, deliveries and their history.
- Rebuilt: vector and word indexes, question cache, trays, storage ledger.
- Travel: the rest, among them events, claims and their states, gaps, disputes, graph, documents and fragments, works, notes, handoffs, skills, pointers, entities, access grants, workflows, cases, forms with versions and submissions, the follows of workflows by mail (events, phases, own title and body), the subscriptions to claims, areas and queries, the external systems (name, address, allowed areas, whether disabled) with what each workflow version tells them, settings, roles and their history, reserved actor names, the admin log, and members as actor id, name, kind, roles with end and reason, admin flag and e-mail.
- A writer and a reader of the package that stream. The reader treats it as hostile: only the expected names, no folder out of it, no link, no repeated entry, limits on entries, size, line length and expansion, and every size and sha256 checked.
- ADR (the next free number), R-ids of a new section in `docs/SPEC.md` and its row in `SPEC_INDEX.md`, and the terms in `GLOSSARY.md`.

### Fuera

- Reading or writing the database, screens, the password, converters.

## Plan de implementación

Tests first in each step, named after their R-id.

1. The classification and the test that compares it with `TenantGuard.tables/0` and the tables of the `networks` schema.
2. The manifest and its validation, pure.
3. Writer and reader; if `:zip` cannot stream, write the container in the project, with stored or deflated entries and Zip64, and check it with `unzip` and Python's `zipfile`.
4. Hostile packages as tests, then ADR, SPEC and index.

## Decisiones ya tomadas

- Ricardo, 2027-01-01: a normal `.zip` with readable data by default; documents included as they are; secrets never travel; ids are kept; forms included; the format has its own version.
- Claude, to be corrected by Ricardo in review of the sprints: what is left out beyond secrets (usage and questions, open form links, MCP event webhooks, which end with their key), and JSON lines instead of one `data.json`, so that it is read without loading it whole.
- Ricardo, 2027-01-01: the webhooks and the mail follows of the workflows travel and must work at the destination, as they are configuration of the workflows. The address of a system, kept encrypted today (XS11), is readable in the package; its signing secret is not in it.
- Each context owns the classification of its tables; the format itself belongs to none. The ADR says where it lives within `boundary`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A tenant table without a class, or a column of a travelling table that is neither declared as travelling nor as left out, fails a test — a test that adds one to the list and sees it fail.
- [ ] A package written by the writer opens with `unzip -t` and Python's `zipfile` — test or script whose output is pasted.
- [ ] Writing and reading a file of 300 MB does not hold it in memory — test that measures the memory of the process.
- [ ] An entry and a package of more than 4 GB are written and read — run once by hand, output pasted.
- [ ] A path out of the package, link, repeated or unexpected entry, wrong size or hash, missing entry, compression bomb and a newer format are each refused with their own reason — one test each.

## Verificación

```bash
cd tejente
mix test --stale
scripts/verify.sh
```

- By hand: open a package with the Finder and read a `.jsonl`.

## Riesgos y límites

- A table classified wrongly leaks a secret or loses data: the reviewer reads the whole list.
- Migrations, schema or public API changes: no.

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
- Start: 2027-01-01T14:11:14+01:00
- Branch: sprint/sprint-179-network-package-format

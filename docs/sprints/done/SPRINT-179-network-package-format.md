---
id: SPRINT-179
title: "The package of a network: its format and what travels"
slug: network-package-format
status: done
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

- [x] A tenant table without a class, or a column of a travelling table that is neither declared as travelling nor as left out, fails a test — a test that adds one to the list and sees it fail.
  - `package_tables_test.exs` of `knowledge` (10 passed) and of `networks` (6 passed): each compares its declaration with the database and expects no gap, then adds `new_table` and `new_column` and expects `{:unclassified_table, …}` and `{:unclassified_column, …}`.
- [x] A package written by the writer opens with `unzip -t` and Python's `zipfile` — test or script whose output is pasted.
  - `writer_test.exs`, "NP7 unzip and the zipfile of Python open the package" (`unzip -t`: "No errors detected"; `testzip()` is `None`). Also by hand with `ditto -x -k` of macOS: extracted `manifest.json`, `files/<sha256>` and `data/knowledge.claims.jsonl`, read as `{"id":"c1","text":"Señal de obra: 30 %"}`. It was not opened by clicking in the Finder.
- [x] Writing and reading a file of 300 MB does not hold it in memory — test that measures the memory of the process.
  - `memory_test.exs` (300 MB file and 200,000 lines). Highest memory of the virtual machine over its baseline in three runs: writing 701, 218 and 671 KB, reading 870, 860 and 875 KB; the control that holds the file whole reads 308,012 to 308,058 KB.
- [x] An entry and a package of more than 4 GB are written and read — run once by hand, output pasted.
  - One file of 4,613,734,400 bytes, a collection and a second file after it, on OTP 27.0.1; files deleted afterwards:

    ```
    written in 2s: 4613735661 bytes
    verify: :ok
    large file bytes: {:ok, 4613734400}
    file after 4 GB: {:ok, "after the large one"}
    read in 5s; highest memory of the VM 86 MB
    unzip -t: No errors detected in compressed data of .../big.zip.
    python zipfile: files/6982… 4613734400 4613734400 0 0
                    data/knowledge.claims.jsonl 12 14 4613734520 8
                    files/e2b8… 19 19 4613734611 0
    testzip: None
    ```
- [x] A path out of the package, link, repeated or unexpected entry, wrong size or hash, missing entry, compression bomb and a newer format are each refused with their own reason — one test each.
  - `reader_test.exs`: `:path_traversal`, `:absolute_path`, `:backslash`, `:unexpected_entry`, `:link`, `:not_a_file`, `:duplicate_entry`, `:encrypted`, `:unsupported_method`, `:data_descriptor`, `:header_mismatch`, `:unaccounted_bytes`, `:not_a_package`, `:truncated`, `:size_mismatch`, `:hash_mismatch`, `:corrupt`, `:missing_entry`, `:count_mismatch`, `:bad_line`, `:compression_bomb`, `:line_too_long`, `:too_many_entries`, `:entry_too_large`, `:package_too_large`, `{:newer_format, 2}`; `:unknown_collection` and `:bad_manifest` in `manifest_test.exs`.

### Fix round 1 (review)

- A huge integer in a line or in the manifest is refused and the file closed (`reader_test.exs`, "NP12 a number too large to decode…": `:too_complex`, and `:bad_line` / `:bad_manifest` with the limit raised, where the decoder itself raises `system_limit`; open handles counted on `/dev/fd`).
- Decoded memory is bounded (`memory_test.exs`, OTP 27.0.1, peak over baseline in three runs): refusing a line of nested arrays 7 MB, a line and a manifest of 3,000,000 objects 8 to 17 MB, a padded manifest of a small package 1 MB (bound asserted 100 and 50 MB); the most complex line taken 37 to 60 MB (bound 400 MB); the manifest of 199,999 files 481 to 533 MB (bound 700 MB). The reviewer's crafted zips are all refused but its two good ones, highest peak +61 MB (a 32 MiB line).
- The largest legitimate rows are taken: "NP13 the largest rows the network writes are within the limits" (6,250 segments of 4,000 characters, a history of 20,000 entries).

## Decisions taken while executing

- **Limits of the JSON, checked before decoding:** depth 128 (the stored documents nest some tens), 500,000 values a line (the largest rows have some tens of thousands), 1,600,000 for the manifest (seven for each of 200,000 entries) and never more than ten for each entry of the zip plus a hundred, numbers of 512 characters (Postgres writes the largest float in 309 digits). The manifest went from 64 to 48 MiB (200,000 entries take some 36). The line stays at 32 MiB: ingest reads files of up to 25 MB and their text travels in one row.
- **The total expansion** a reader takes is now 200 times the file plus 1 GiB (before: above 1 GiB, 200 times), so that the writer can guarantee it.
- **Collection names** are limited to 63 characters a part.

- **Where it lives:** the format in `Tejente.Shared.NetworkPackage`; `PackageTables` in `shared/infrastructure` of `knowledge` and of `networks` (ADR-156).
- **Own zip writer and reader, not `:zip`:** the worktree runs OTP 27.0.1, whose `:zip` has no Zip64. Nothing of `:zip` is used, so OTP 27.3.4.12 adds no assumption.
- **Numbers of sequences do not travel** (`seq`, and `id` of the role histories and the admin log): several tables are keyed by them alone. Lines go in their order and are numbered again.
- **The reader takes only the shape the writer gives:** no comment, data descriptor, extra field but Zip64 or gap. A package zipped again by another tool is refused.
- **Left out, to be corrected in review:** `status`, `origin`, `opened_by` and `own_ai_key_required` of a network; `llm`, `quotas`, `vault_prefix` and `encryption_key_ref` of the settings; `joined_at` and `wake_on_handoff` of a member (the sprint lists the fields of a member); `answer_verdicts` and `work_claims` as rebuilt; `skill_refusals` with the installs; the unconfirmed draft and the last test of an external system.
- **Out of the `jsonb`:** the lease of a work, the vectors of gaps and query subscriptions, `webhook_url` of an entity. Ids and names of keys stay as history.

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

- Branch: feat/export-import-network (local chain)
- Worktree: ../tejente-SPRINT-179
- Executor agent: sprint-executor (sonnet)
- PR: the one of the branch `feat/export-import-network` for the five sprints of the chain, opened and merged on the word of Ricardo (2027-01-01)
- CI: not run
- Review: sprint-reviewer: 2 blockers in the reader (decoder raising, memory of the decoded JSON), fixed in round 1; the diff of the fixes was read by the orchestrator
- Merge (commit):
- End:
- Notes / blockers: not run: S3, CI, `scripts/verify.sh`, OTP 27.3.4.12 (tests on 27.0.1). Tests were `mix test --stale`. Four failures also happen on the base 759ede57: MC1 and MC4 of the web (date 2027-01-01 written in the test), PF42 and PF44 of knowledge (local Postgres 17.11, cause not confirmed).
- Start: 2027-01-01T14:11:14+01:00
- End: 2027-01-01T14:50:07+01:00

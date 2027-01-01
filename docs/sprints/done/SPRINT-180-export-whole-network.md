---
id: SPRINT-180
title: Export a whole network in the background
slug: export-whole-network
status: done
priority: 58
created_at: 2027-01-01
depends_on: [SPRINT-179]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [export, security, vault]
---

# SPRINT-180 — Export a whole network in the background

## Objetivo

The administrator of a network can ask for its whole export, which is prepared in the background, downloaded as a zip and removed after seven days. Without a screen until SPRINT-182.

## Contexto

- Case `case_8c3eaae4-4838-44b3-a857-7133e29a5717`, planning work `work_afe020d9-25d2-437b-a8d1-f1fdff3cc985` (the agreed design), note `document_66716c47-a3c3-421d-99ca-832a7cd34275` of the network muse-ricardo.
- Code read at `dev` 937c5b9b.
- Chain: SPRINT-179 format, 180 export, 181 import, 182 members and screens, 183 password, old formats and guide.
- Read TN6, TN10, TN12-TN14, MB1, CU20-CU23, CU31, CU32, OR10-OR14, ADM1-ADM5, ADR-119, ADR-127 and ADR-149.
- `Sql.read_only/2` gives one read only transaction of a network; whether all its queries see one snapshot depends on its isolation, and must be checked. `networks` and `accounts` are other repos.
- A download of custody already streams a sealed file (`custody_plug.ex`, `TransferGate`).

## Alcance

### Dentro

- Use cases to ask for an export, see its state, download it and remove it. Only an admin of the network by membership, a person signed in on the web; never an API key nor the instance account. TN6 is amended.
- It works with the network suspended: the export is not a write of the content. Not with a deleted one.
- One export of a network at a time; asking again while one is prepared answers that one. States: preparing with progress, ready, failed with a reason, expired.
- The export holds everything that travels, also what whoever asks cannot see.
- The rows of `knowledge` come from one snapshot. What changes in `networks` meanwhile leaves no broken reference: the order of the reads and the check before finishing are in the ADR.
- Files are read after the rows without a long transaction. A content shredded meanwhile is listed in the manifest as missing with its document retired; any other unreadable file fails the export and names the document.
- The package is kept sealed with the key of the network, in the vault backend configured, and opened while it is downloaded, from any server with S3. It is not a document: custody does not list it and it does not count in the limit of the demo.
- Removed seven days after it is ready, on request, when a new one is ready, and with the network (TN10).
- The other administrators, if any, are told by mail when there is mail, without the content. The admin log records the request, each download and the removal.
- One server prepares it, under a lease as in CU31; if it dies, another starts it again and no partial file stays. The work takes turns with the other background processes (TN14).
- No room on the disk: it fails saying so and leaves nothing.

### Fuera

- Screens (SPRINT-182), the password (SPRINT-183), MCP.
- `network.json` of the instance admin, which does not change.

## Plan de implementación

Tests first in each step, named after their R-id.

1. Migration of the table of exports and its use cases with in-memory adapters.
2. The reader of each context for what travels, then the assembler at the composition root.
3. Storage, download, expiry and purge, on disk and on S3.
4. Notices, admin log, ADR, SPEC (TN6) and context map.

## Decisiones ya tomadas

- Ricardo, 2027-01-01: the network admin exports; complete, with an informative notice to the other admins that blocks nothing; seven days; suspended networks too; goes with the network when the demo ends.
- Claude: the file is sealed on the server and a new export replaces the previous one.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

Evidence unless said otherwise: `tejente/apps/tejente_web/test/tejente_web/network_export_test.exs`, run on Postgres and the disk vault with
`mix test` (48 passed, 4 excluded: the S3 ones, after fix round 1). Affected suites after that round: knowledge
4011/4013 with `--stale` (PF42, PF44 fail on the base), networks 334, accounts 250, shared 89, event_bus 38, knowledge
contracts 2; web 1222/1223 and 1591/1592 in two partitions (MC4 and MC1 fail on the base).

- [x] In a rich network the counts of the manifest are those of the tables, and every document is there with its hash — integration test on disk and on S3.
  - Disk: met. "NX3 the manifest counts what the tables hold", "NX6 every document is there with its hash…".
  - S3: met, run during SPRINT-181 on a local SeaweedFS 4.58 (the image of CI): `network_export_s3_test.exs`, 4 passed, once the setup of the tests was corrected (key of the instance, a name that clashed with the tag).
- [x] Secrets seeded in every place the classification leaves out are not in the bytes of any entry — "NX4 no secret of any place left out is in the bytes of any entry": unzips and searches plain, base64 and hex. API keys are the real ones of the world and their sha256; the others are rows written straight into their tables.
- [x] Follows, subscriptions, external systems with their address, and `notifies` — "NX3 follows, subscriptions, systems with their address and notifies travel".
- [x] A claim and a shared document that the admin cannot see — "NX3 a claim and a document the administrator cannot see travel".
- [x] Refused: member, API key of the admin, admin of another network, instance account — one "NX2 …" test each, plus nobody signed in and an admin who stopped being one.
- [x] Writes during the export leave no dangling reference — "NX5 what is written while the rows are read is in none of them…" (fails with `READ COMMITTED`: 2 documents instead of 1; passes with `REPEATABLE READ`) and "NX5 writes that race the export…".
- [x] After seven days, and after deleting the network, there is no file nor row of it — test with the clock, disk and S3.
  - Disk: met. "NX9 after seven days…", "NX9 NX14 a deleted network…".
  - S3: met, same run: "NX9 on S3…", with the objects of the bucket listed.
- [x] A server that dies half way: another finishes and one file is left — "NX8 a server that dies half way…".
- [x] The file kept on the server does not open as a zip nor contain a known text — "NX10 what the server keeps opens as no zip…".

## Verificación

```bash
cd tejente
mix test --stale
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- By hand: export a demo network and open the zip.

## Riesgos y límites

- A complete copy of the company leaves through one button: the permission and the download address are what the reviewer looks at first.
- A long snapshot holds back the vacuum: measure it and set a limit.
- Migrations, schema or public API changes: yes, a new table; rolled back by not using it.

## Decisions taken while executing

- Requirement ids NX1-NX15 (EX was taken), NP14 and NP15 for the format; ADR-157.
- An own background process (`ExportWorker`), not the scheduler: its ticks have 120 s and skip suspended networks.
- Snapshot: `REPEATABLE READ, READ ONLY`, ten minutes at most (configurable). Measured on this machine, rows
  alone: 10,000 claims and 50,000 events 0.8 s; 100,000 claims and 500,000 events 7.9 s (repeated rows, few other
  tables).
- `networks` is read before and after the snapshot; structural tables must match, up to three reads.
- A file gone that nothing holds (an older state of a claim) is listed as missing with reason `not_kept`; one
  only a retired document had, `retired`; anything still held fails the export.
- `knowledge.files` is a collection that is not a table: name, media type, area, visibility and retention of every
  file, since for a custody-only one they are only in the vault. SPRINT-181 takes it from
  `PackageRows.collections/0`.
- The stored object is 32 random bytes and then the zip, so that depositing the downloaded zip never makes the
  same vault object, which removing the export would destroy.
- The manifest of any package may now say 100,000 values, so that the missing list of a small one fits (NP13).
- Download by a browser session route, no token. A download is logged when it is granted, never for a HEAD.
- Admin log through a new contract event, `knowledge.network_export.acted.v1`.
- The use cases are tested on Postgres through the web composition; the store has a contract run in memory and on
  Postgres. Its `pending` and the `PackageRows` port are exempt from the contract suite (only the database can
  answer them), which changed the guard list in `contract_coverage_test.exs`.
- Not every test was seen failing first. The shared tests (NP14, NP15) were red before the code. The web
  integration tests were written after the `knowledge` modules and before the delivery edge was complete; their
  first runs failed mostly on setup. The store contract was written after the store.
- After three attempts a preparation fails as `interrupted`.

Fix round 1 (review):

- Only the holder of the lease drops the contents of the row, and only when marking it failed succeeded. Before,
  a server that had lost its lease destroyed the ready export of the one that took over.
- Settled by the orchestrator with crux-engine, confidence medium: a ready export or one being prepared keeps,
  until removed or expired (7 days), the text of an entity purged and the content of documents retired after its
  snapshot. The sprint lists when an export is removed and this is not there; backups already do the same and EN21
  does not touch the vault. Whoever needs it gone removes the export. It would change if a legal demand needs
  erasure to reach exports at once (NX15, ADR-157).
- There is no rate limit: each new export mails the other administrators.
- A node with `TEJENTE_JOBS_INTERVAL=0` refuses the request, even if another node would prepare it.
- A new ready export does not cut a running download of the old one on the disk vault; on S3 it does once the
  cleaner removes the object. Documented, not delayed: it would need a change to the vault port.
- A member removed during the export resolves to `reserved_actors`, which travels.
- A stalled server that stores after the export was removed and dies before saying so leaves one content in the
  vault until the network is deleted.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Branch: feat/export-import-network (local chain)
- Worktree: ../tejente-SPRINT-179
- Executor agent: sprint-executor (sonnet)
- PR: the one of the branch `feat/export-import-network` for the five sprints of the chain, opened and merged on the word of Ricardo (2027-01-01)
- CI: not run
- Review: sprint-reviewer: 1 blocker (a server that lost its lease destroyed the ready export of another), fixed in round 1; the diff of the fixes was read by the orchestrator
- Merge (commit):
- End:
- Notes / blockers: the S3 tests were run later, during SPRINT-181. Not run: CI, `scripts/verify.sh`, the check by hand (to be done with the screens of SPRINT-182). Tests were `mix test --stale`; only MC1, MC4, PF42 and PF44 fail, as on the base 759ede57.
- Start: 2027-01-01T14:50:08+01:00
- End: 2027-01-01T16:12:02+01:00

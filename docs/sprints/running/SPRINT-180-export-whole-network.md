---
id: SPRINT-180
title: Export a whole network in the background
slug: export-whole-network
status: running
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

- [ ] In a rich network the counts of the manifest are those of the tables, and every document is there with its hash — integration test on disk and on S3.
- [ ] Secrets seeded in every place the classification leaves out (API key, AI key, mail password, one-time secret, signing secret and PIN of an external system, form link, secret of an MCP webhook) are not in the bytes of any entry — test that unpacks and searches.
- [ ] Follows, subscriptions, external systems with their address, and `notifies` of the workflow versions are in the package — test.
- [ ] A claim and a shared document that the admin cannot see are in the package — test.
- [ ] A member, an API key of the admin, the admin of another network and the instance account are refused — one test each.
- [ ] Writes during the export leave no reference to an object that is not in the package — concurrent test.
- [ ] After seven days, and after deleting the network, there is no file nor row of it — test with the clock, disk and S3.
- [ ] A server that dies half way: another finishes and one file is left — test.
- [ ] The file kept on the server does not open as a zip nor contain a known text — test.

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
- Start: 2027-01-01T14:50:08+01:00
- Branch: feat/export-import-network

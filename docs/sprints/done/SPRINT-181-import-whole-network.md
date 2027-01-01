---
id: SPRINT-181
title: Import a whole network as a new one
slug: import-whole-network
status: done
priority: 56
created_at: 2027-01-01
depends_on: [SPRINT-179, SPRINT-180]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [import, security, vault]
---

# SPRINT-181 — Import a whole network as a new one

## Objetivo

The instance administrator can bring a package into the instance and the network appears complete, with the same ids, or does not appear at all. Without a screen until SPRINT-182.

## Contexto

- Case `case_8c3eaae4-4838-44b3-a857-7133e29a5717`, planning work `work_afe020d9-25d2-437b-a8d1-f1fdff3cc985` (the agreed design), note `document_66716c47-a3c3-421d-99ca-832a7cd34275` of the network muse-ricardo.
- Code read at `dev` 937c5b9b.
- Chain: SPRINT-179 format, 180 export, 181 import, 182 members and screens, 183 password, old formats and guide.
- Read TN1-TN14, AUTH21, AUTH22, CU20-CU24, CU31, IV1-IV3, ADR-111, ADR-113 and ADR-119.
- `networks.network.created.v1` makes the status of the network and its network skill (`TejenteWeb.NetworkSkillSubscriber`): an imported network already brings its skill.
- `network_status` without a row means active: the import must record its own state before any content.
- Schedulers run only for `active` networks.

## Alcance

### Dentro

- Upload of the package in parts, sealed, by the instance account only, reusing what custody has for parts. Limit of size configurable, with a default written in the guide. What is uploaded is removed when the import ends and, if abandoned, after a day.
- The package is checked whole before writing any content: format, hashes, counts, every row against the columns and types of its collection, and every reference.
- The id of the network is that of the package, or another that the instance admin gives when it is taken, a deleted one included. The server sets `network_id` on every row; it is never read from the file.
- State `importing`: nobody reads, writes or is invited, no scheduler runs and no notice, mail or webhook leaves. It becomes `active` in one step at the end.
- Rows go in by batches in their order, so that history reads the same. Importing publishes no event of what it inserts.
- Files are sealed with the key of the new network in the backend of this instance.
- If anything fails or the server dies, what was imported is purged as in TN10 and the id is free again. Retrying the same request makes no second network.
- The instance admin gives the e-mail of the network administrator. An address of a platform account is refused (AUTH21). If it is a member of the package, they keep their actor id, with `admin` and `role:admin`; if not, a new actor. They come in by the invitation of AUTH22; the instance admin never reads the content.
- The other members are kept as awaiting: actor id, name, kind, roles and e-mail, without access. Their names show in the history, and owners and assignees keep resolving.
- The network is born as one of the instance: no expiry, storage limit or demo credit; no AI key nor mail.
- External systems come in with their address, areas and the workflows that name them, each with a new signing secret, waiting for the PIN and the test of XS3-XS5. Once confirmed, notices and phases work without touching the workflow. Nothing is sent before, so the origin and the copy do not both call the same system without somebody deciding it.
- Before that, what happens in a case is not queued for the system, and a phase that is the system's says that it waits for its confirmation; confirming it sends the notice of the phases open then, with a new code.
- Follows and subscriptions come in with their person. Those of who waits are kept, not ended by WF46, and send nothing until the person joins; from then on they tell what happens, not what happened before.
- Leases and works taken by an agent are released.
- Indexes are rebuilt in the background once active, with a state that search and `whoami` can tell. Without AI the search by words works.

### Fuera

- Screens and inviting those who wait (SPRINT-182), old formats and the password (SPRINT-183).
- Importing into an existing network, or part of a package.

## Plan de implementación

Tests first in each step, named after their R-id.

1. The state `importing` in `networks` and in the projection of `knowledge`, with its doors closed.
2. Upload and check of the package.
3. Insertion of each context, then the files.
4. Failure, death and retry; then the end: administrator, members who wait, indexes.
5. Round trip test, ADR, SPEC, context map.

## Decisiones ya tomadas

- Ricardo, 2027-01-01: only the instance admin imports, gives the e-mail of the administrator and gets no access; members wait; ids are kept; a new network always.
- Existing rule, AUTH21: that e-mail is not the one of the instance account; the same person uses another account.
- Ricardo, 2027-01-01: webhooks and mail follows of the workflows must work after importing. Claude: with the PIN and the test that any new address needs here, because the signing secret does not travel.
- Claude: an `importing` state instead of one transaction, because files are stored outside transactions.
- Ricardo, 2027-01-01: export and import work whatever the storage of the origin and of the destination, with the documents inside the zip.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Exporting, importing and exporting again gives the same collections, ids and hashes, except the members' access and what the ADR lists — test, disk to S3 and S3 to disk.
  - `network_import_storage_test.exs` compares every collection of both packages (`ImportHelpers.differences`) for disk to disk, disk to S3, S3 to disk and S3 to S3, on a local S3 server; `network_import_test.exs` "NI5 every row and content" for disk.
  - The network of the matrix is now one built through the use cases with something in every travelling collection (`RichWorld`), and `network_import_rich_test.exs` checks that none is empty (no exception) and imports it.
- [x] Two networks with the same ids in one instance do not see each other — test.
  - `network_import_doors_test.exs` "NI6 two networks with the same ids do not see each other, and files are sealed apart".
- [x] While it imports, web, MCP, search, schedulers and invitations behave as if it did not exist — one test each.
  - `network_import_doors_test.exs`, describe "while it imports": web, MCP, API key, knowledge (search and schedulers), invitations and listing, events and mail, previous release. Public form links: `network_import_review_test.exs` "NI2 an open link of a form answers as for no link while it imports".
- [x] A failure injected after each step, and a server that dies, leave no row, file nor id taken — tests.
  - `network_import_doors_test.exs` "NI8 a failure after any step leaves nothing and the id is free", "NI8 a server that dies ...", "NI9 a server that comes back after losing its lease ...".
- [x] A package whose rows name another network, an unknown column or a missing reference is refused before writing — tests.
  - `network_import_hostile_test.exs`, the "NI3" tests (other network, unknown column, missing reference, wrong type) and the "NI4" ones.
- [x] The instance admin cannot read a claim after importing — test.
  - `network_import_test.exs` "NI1 the instance administrator gets no access to the network".
- [x] After the PIN and the test, a case of an imported workflow notifies its system with the new secret, and a phase of the system that was open goes on — test. Before, no request leaves for the address — test.
  - `network_import_test.exs` "NI13 nothing is sent before the PIN and the test, and then the open phase goes on".
- [x] A follow of the administrator sends its mail with its own title for an event after joining; that of somebody who waits sends nothing and is still there — test.
  - `network_import_test.exs` "NI12 the follow of who joined sends its mail with its title; who waits is sent nothing".
- [x] No mail, webhook or event leaves for imported content, and there is one network skill — test.
  - `network_import_doors_test.exs` "NI2 no event, notice or mail leaves while it is written..." and "NI11 once active there is one network skill and no mail but the invitation".
- [x] The administrator whose e-mail is in the package comes in and has their works and authorship — test.
  - `network_import_test.exs` "NI13 ..." (the administrator of the package joins and keeps works and authorship).
- [x] Search by words answers at the end, and by meaning once indexed — test with the stub embedder.
  - `network_import_test.exs` "NI12 search answers by words and by meaning once indexed..." and "NI12 with no model the network works and its words are indexed".
- [x] A network exported from an instance with local storage is imported in one with S3, and the other way round, with its documents inside the zip: every document downloads at the destination with the same bytes, name and media type — test for disk to disk, disk to S3, S3 to disk and S3 to S3 (NI15).
  - `network_import_storage_test.exs`, the four cases passed on a local SeaweedFS 4.58, each side with its own storage and key and the origin deleted before importing (`Result: 8 passed` with `network_export_s3_test.exs`).

## Verificación

```bash
cd tejente
mix test --stale
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- By hand: import on a second local instance what the first one exports.

## Riesgos y límites

- During a rolling deploy the previous release does not know `importing`: it must not show the network as active. Expand first if needed.
- Skills and workflows of a package are instructions for agents: the import says that the package must come from somebody trusted.
- Migrations, schema or public API changes: yes, additive; rolled back by not importing.

## Decisions taken while executing

- The rows of `networks` are written only at activation; until then the import holds a reserved row (status `deleted`, `importing_job`), so the previous release never sees it as active.
- A server that dies: another one purges what it wrote and marks the import failed (`interrupted`); it is not resumed. Every write and purge is fenced by lease and epoch.
- Members who wait are a table of their own (`networks.awaiting_members`), not memberships without a user.
- Size limit of a package: `TEJENTE_IMPORT_MAX_MB`, default 5120.
- A request asked again with the same id is the same import.
- One query more in the configuration of a network (who waits) and one in search and `whoami` (indexing); the numbers of `query_counts_test.exs` were updated.
- What a package does not restore and the residual risks are in ADR-158.
- After the first review: a cancel accepted at any step ends the import; the opening counts rows and files against the manifest and a network deleted by somebody else is never opened again; a suspension while indexing holds; indexing is given up after five attempts, with the network left active.
- A suspended network arrives active, as this sprint says: only the instance account imports. Left as it is; the user is told.
- The rows of `networks` of a package are limited to 200 000 and 128 MiB, as they are held in memory. The export has no such limit (ADR-158).
- The check asked the database for the required columns once for each row; now once for each batch (200 000 rows: from about 126 s to about 7 s).
- After the second review: a value is refused only when code would turn it into an atom, a struct or a permission, or fail on it. The action of both histories and the event of the admin log are text; `gaps.proposal` is not a reference; `request_id`, `source_id` and the id an external system gives a work note are free text; an unanswered yes or no is taken.
- One purge of an id at a time (advisory lock of the session); a renewal of the lease that fails is tried again; an indexing given up is said as `failed` in `search` and `whoami`, and `NetworkImports.reindex/2` (instance account) has it tried again, also after `no_model`.
- The two windows with a node of the previous release (between the two reservations, and around the activation) are not closed and are declared in ADR-158.
- The user authorised a third review round for this sprint (2027-01-01); it is the last.
- Third review: one form rule with the writers (`Identity`, `Network.name/1`). Writers now refuse an actor id over 300 bytes, and a name, actor id or e-mail held by who waits; a package that already holds such a clash is taken (the one who joined keeps e-mail and name). The previous release no longer marks a reserved row deleted (trigger in this sprint's knowledge migration, edited and applied again; the networks one too, for `text` columns). Unanswered yes or no written as no.
- Open, for the user: a member an administrator named `system`, `system:…` or `instance-admin` exports and is refused on import, as the writers take those ids (AUTH22 test) and the import refuses them (NI4).

## Verification run

- `MIX_ENV=test TEJENTE_TEST_S3=off`, from `tejente/`: `mix test --stale` for the other apps, then from the root networks and accounts (334 and 250 passed), shared (89), event_bus (38, 2 excluded), knowledge (4008 of 4013: 3 contract coverage failures fixed since, PF42 and PF44 fail on the base).
- Web in two partitions: 1235 of 1237 and 1611 of 1612 passed; PF7 fixed afterwards, MC4 and MC1 fail on the base. Import tests after the last change: 35 passed, 3 excluded (S3).
- `mix format --check-formatted`, `mix compile --force --warnings-as-errors`, `mix credo --strict`, `scripts/verify_boundaries.sh`, `mix ddd.check_migrations`: clean. Both new migrations rolled back and applied again.
- Not run: S3 tests, `scripts/verify.sh`, the import by hand on a second instance.
- After the first review, with S3 on (`localhost:8333`): shared 89, event_bus 38 (2 excluded), knowledge 4140 of 4142 (PF42 and PF44 fail on the base), networks 337, accounts 250; web in two partitions 1196 of 1197 and 1691 of 1692 (MC4 and MC1 fail on the base). Format, compile with warnings as errors, credo --strict, boundaries and check_migrations clean.
- Check of the import over the data the web MCP and knowledge tests leave (by hand, on a copy and a database of its own, both removed): web 787 networks, 22 586 rows of `knowledge` and 12 377 of `networks`, one refusal (`skill_versions.data = {}`, written by `network_skill_discovery_test.exs` on purpose); knowledge 542 states checked, 38 416 rows, refusals only on rows the tests write by hand (edge type `refines`, gap state `discarded`, claim and event documents that are not `Codec` ones, `share_with` as a string, and references to rows never written). File contents are not part of that check.
- After the second review, with S3 on: shared 92, event_bus 38 (2 excluded), knowledge 4140 of 4143 (PF42 and PF44 fail on the base; EV16 "the store calls do not grow..." failed once in the full run and passed 40 of 40 three times alone, in code this sprint does not touch), networks 338, accounts 249; web in two partitions 1261 of 1262 and 1632 of 1633 (MC4 and MC1 fail on the base). Format, compile with warnings as errors, credo --strict, boundaries and check_migrations clean.
- After the third review, with S3 on, `mix test --stale`: shared 92, event_bus 38 (2 excluded), knowledge 4142 of 4144 (12 excluded by tag; PF42 and PF44 fail on the base), networks 349, accounts 249; web in two partitions 1638 of 1639 and 1261 of 1262 (MC1 and MC4 fail on the base). Format, compile with warnings as errors, credo --strict, boundaries and check_migrations clean. Both migrations of this sprint, edited in this round, rolled back and applied again.
- S3 cases, with a server: `cd tejente && docker compose up -d s3 && MIX_ENV=test mix test apps/tejente_web/test/tejente_web/network_import_storage_test.exs`

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Branch: feat/export-import-network (local chain)
- Worktree: ../tejente-SPRINT-179
- Executor agent: sprint-executor (sonnet)
- PR: the one of the branch `feat/export-import-network` for the five sprints of the chain, opened and merged on the word of Ricardo (2027-01-01)
- CI: not run
- Review: three independent reviews. 1st: 8 blockers (cancel ignored, incomplete or deleted network opened, atoms from a package, vault purge under a lock, logs, unchecked jsonb, storage test). 2nd and 3rd: 2 each, legitimate networks refused. All fixed in three rounds, the third authorised by Ricardo; the diff of the third was read and its tests run again by the orchestrator, with no fourth review
- Merge (commit):
- End:
- Notes / blockers: S3 tests run on a local SeaweedFS 4.58. Not run: CI, `scripts/verify.sh`, the import by hand on a second instance, a real server of the previous release. Tests were `mix test --stale`; only MC1, MC4, PF42 and PF44 fail, as on the base 759ede57. Open for Ricardo: a member named `system`, `system:…` or `instance-admin` exports and is refused on import.
- Start: 2027-01-01T16:12:02+01:00
- End: 2027-01-01T19:18:21+01:00

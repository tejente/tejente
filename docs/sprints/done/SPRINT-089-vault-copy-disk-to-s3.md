---
id: SPRINT-089
title: Copy an existing disk vault to S3 and then remove the local copy
slug: vault-copy-disk-to-s3
status: done
priority: 28
created_at: 2026-12-22
depends_on: [SPRINT-088]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [vault, storage, s3, migration]
---

# SPRINT-089 — Copy an existing disk vault to S3 and then remove the local copy

## Objetivo

Whoever runs a server with documents on disk moves to S3 with a command, without handling files by hand, and removes the local copy once S3 works.

## Contexto

- Case `case_38ac6752-30cb-4d90-9b62-dcef2b8c9d5b`, planning work `work_2ca2f08d-3126-40c3-b92c-d4755eb7e9d9`. Code read at `dev` 71e07a5; read what SPRINT-087 and SPRINT-088 merged.
- On disk: `<dir>/<network>/vault_<sha256>.{bin,json}`; the record holds the wrapped key, and a record without `format` is the single-block format.
- The server runs from a release: the commands must work there, without `mix`.

## Alcance

### Dentro

- [ ] A release command copies every file of every network to the bucket and its record to PostgreSQL, keeping ciphertext, key, format and retention, and verifies that each object opens with the sha256 of its ref.
- [ ] It can be stopped and run again: what is already copied is skipped, what failed is retried, and it ends with counts and the refs that failed (non-zero exit).
- [ ] It never brings back what was shredded in S3 mode: shredded refs leave a mark that the copy respects, cleared when the same content is deposited again.
- [ ] A later run removes from S3 what came from the disk and was shredded on disk since the previous run. It never removes what was deposited directly in S3.
- [ ] A second command removes the local copy: it asks for an explicit confirmation flag, refuses unless the backend is `s3` and every local file is either verified in S3 or shredded, and can be run again.
- [ ] Parts of unfinished uploads are not copied; the documentation says to send them again.
- [ ] Operator guide: the order (copy, switch, copy again, check, remove the local copy), what returning to `disk` loses, that until the local copy is removed it still holds the keys of documents retired later, and that with S3 the backup of the files is the provider's or the operator's, together with the database and `TEJENTE_VAULT_KEY`.

### Fuera

- Copying from S3 back to disk.
- Automatic copy at start.
- Changes to the backup job or the panel.
- Provider-specific setup.

## Plan de implementación

1. Tests of the copy over a disk vault with both formats, retention and shredded files; see them fail.
2. The copy and its verification.
3. The removal command.
4. Guide, spec and `README`.

## Decisiones ya tomadas

User, 2026-12-22:
- Repeatable command with hash verification; the disk stays as a way back.
- A separate command removes the local copy once S3 is confirmed.
- With S3 the backup of the files belongs to the provider or the operator.
- Merge automatically with green tests.

Planner (correct if wrong): the mark of shredded refs and the reconciliation of later runs.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] After the copy, every document downloads in S3 mode with its sha256, in both formats — test.
- [x] Interrupting the copy and running it again ends complete, without duplicates — test.
- [x] Shred in S3 mode, then copy again: the content stays unreadable — test.
- [x] Shred on disk after a first copy, then copy again: it is gone from S3 — test.
- [x] A corrupt local file is reported, the rest is copied and the exit is non-zero — test.
- [x] The removal command refuses without confirmation, in `disk` mode, or with a file not yet in S3 — tests.
- [x] Both commands run in the built release image — command and output in the PR, or reported as not verified. (The image was not built: not verified. Run from a local release.)

## Verificación

```bash
cd tejente
scripts/verify.sh
```

## Riesgos y límites

- The removal command destroys data: it must never touch anything outside the vault's network folders.
- Never run it against a real installation.
- Migrations, schema or public API changes: at most new columns or a table for the marks (expand only).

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
- Start: 2026-12-22T21:50:02+01:00
- Branch: sprint/sprint-089-vault-copy-disk-to-s3
- The user, in chat on 2026-12-22: work locally, no push and no PR until they confirm. This rules over `auto_merge: true`.

### Choices of the executor

Narrowest and most reversible option in each case (ADR-106 has the design).

- **Folders of deleted and unknown networks** are neither copied nor removed; they are reported and are not a
  failure. They do not block the removal: it leaves them, and the operator removes them by hand. With a wrong
  database every folder is unknown and nothing is touched.
- **Shredded** needs database evidence (nothing points at the content, and a retired document had it or S3
  marked it). A file that is only missing stays in S3. This also covers what was retired on S3 before there
  were marks. Limit: content stored with no document whose import produced nothing may stay in S3.
- **Parts of unfinished uploads** (`.stage`) are not copied and not removed, only counted.
- **The first copy runs while the server is on disk**, with `TEJENTE_VAULT_BACKEND=s3` in front of the command
  only. Limit: the removal cannot tell what a running server is serving from; the guide says to run it after
  the switch.
- **A recorded file is skipped by the copy** without reading its object again. A damaged object is found by the
  removal, which refuses; the guide has the repair.
- **Removal** refuses while something shredded on disk is still in S3, and clears the disk origin before it
  deletes, so a later copy never takes a removed file as shredded.
- **Review, round 1.** Removal looks again at each ref before deleting it (ADR-106). `DiskVault` now writes back
  a content whose record is there and whose file is not: a change outside the two commands, needed so a deposit
  that overlaps the removal heals. Folders of files and none of a known network stop both commands. A wrong
  `TEJENTE_VAULT_KEY` has its own message.
- **Review, round 2.** A removal killed half way is recovered by the next copy or removal (ADR-106). A file of a
  retired content is kept for an hour after it was written. With a server still on disk during the removal the
  only copy of a content can still be lost: the guide says every server must be on S3 first.
- **Seen, not fixed (outside this sprint):** `tejente_accounts` `LoginCodeTest` "CL2 the eleventh request from
  one IP" is unstable: its random fixture e-mail can collide (`:email_taken`). Seen once in a full run.

### Not verified

- The built image (no Docker here): the commands were run from `MIX_ENV=prod mix release` on this machine.
- A real S3 server: the runs used the local S3 stub. The tests of `vault_migration_s3_test.exs` passed once
  against that stub (its keys swapped in for the run) and have never run against a real server.

- Orchestrator: three independent reviews. First: one blocker (the removal could delete a file changed after it was checked), fixed in e76a67e.
  Second: one blocker (files set aside by a killed removal), fixed in 9c0bbec. Third, of 9c0bbec: no blockers, with the whole guide followed on a
  local release. Not verified: a real S3 server (CI runs it), the image, Linux and GNU `mv`.
- Known limit: with several set-aside records of one ref, the first by name is put back, which may carry a shorter retention until the removal runs.
- End: 2026-12-22T23:21:08+01:00

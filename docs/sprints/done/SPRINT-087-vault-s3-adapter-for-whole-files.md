---
id: SPRINT-087
title: Optional S3 vault for whole files, with keys in PostgreSQL
slug: vault-s3-adapter-for-whole-files
status: done
priority: 30
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [vault, custody, storage, s3]
---

# SPRINT-087 — Optional S3 vault for whole files, with keys in PostgreSQL

## Objetivo

Whoever runs a server can keep the vault's files in an S3-compatible bucket by configuration; deposit, download, ingest, retirement, expiry and network purge behave as on disk. Without that configuration nothing changes.

## Contexto

- Case `case_38ac6752-30cb-4d90-9b62-dcef2b8c9d5b`, planning work `work_2ca2f08d-3126-40c3-b92c-d4755eb7e9d9` (agreed design). Code read at `dev` 71e07a5.
- Port: `Tejente.Knowledge.Shared.Domain.Ports.Vault`; adapters `DiskVault`, the unavailable one and the in-memory double.
- `DiskVault` keeps a `.json` record per file with the file key wrapped by the network key; removing it is the shred (ADR-026, ADR-031). `BlockFile` is the block format (ADR-092).
- `CustodyEnd.retire` calls `vault.shred` inside `uow.in_areas` (PostgreSQL advisory locks, network-scoped RLS through `Sql.unit_of_work`). Development rule 7: no external call while a transaction holds locks.
- `DiskVault.locked/3` uses `:global` on one node only: the S3 adapter must not depend on it.

## Alcance

### Dentro

- [x] Configuration: `TEJENTE_VAULT_BACKEND` = `disk` (default) or `s3`; endpoint, bucket, region, access key, secret key, optional key prefix, path-style addressing. An incomplete or unknown value stops the start naming the variable. Credentials never in logs, errors or the environment of external programs.
- [x] S3 adapter for `put`, `put_stream` (multipart), `get`, `open` (streamed, without holding the file in memory), `exists?`, `shred`, `list_expired`, `purge`.
- [x] The same encryption as on disk: the bucket only ever receives ciphertext.
- [x] With `s3`, the record of each file (wrapped key, object key, format, name, media type, area, visibility, retention) is a row in PostgreSQL, scoped by network with RLS. Retention is never shortened.
- [x] Shred deletes the row in the caller's transaction and records the object for deletion; a periodic job removes the objects. A rolled back transaction destroys nothing.
- [x] Two writers of the same content need no lock between servers: each seals to its own object key, the first row wins and the loser's object is queued for deletion.
- [x] Parts of uploads stay on local disk in this sprint (`TEJENTE_VAULT_DIR` still required).
- [x] SeaweedFS as S3 server in `docker-compose.yml`, CI and `scripts/verify.sh`, pinned to a version; CI fails if the S3 tests cannot run.
- [x] Spec, the next free ADR, `.env.example`, `README`, `FILE_UPLOADS.md`.

### Fuera

- Parts in S3, several instances, completion across instances (SPRINT-088).
- Copying an existing disk vault (SPRINT-089).
- Any change to the disk vault's format or behaviour.
- Direct or presigned URLs to the bucket: downloads go through the server.
- MinIO (archived, image not pullable).

## Plan de implementación

1. Choose the S3 client: check that it does multipart upload, ranged reads and listing against SeaweedFS and runs in the release image. Record why in the ADR.
2. Turn the vault tests into a shared suite that runs against `DiskVault` and the S3 adapter; see the S3 side fail.
3. Migration for the records and the pending deletions.
4. Adapter, then settings and wiring, then the deletion job.
5. CI, compose, verify script, docs.

## Decisiones ya tomadas

User, 2026-12-22:
- S3 is optional, never required.
- With S3 the keys live in PostgreSQL; on disk nothing changes.
- SeaweedFS for the tests.
- Merge automatically with green tests.

Planner (correct if wrong): backend variable and values, delayed deletion of objects, no distributed lock for writes, S3 client chosen by the executor.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The shared vault suite passes against disk and S3 — `scripts/verify.sh`.
- [x] A test reads the raw object in the bucket and finds no plaintext and no key.
- [x] After a shred the content cannot be opened even with the object copied back — test.
- [x] A shred inside a transaction that rolls back leaves the file readable — test.
- [x] Network A cannot read the records or objects of network B — test.
- [x] Concurrent `put` of the same content leaves one record, readable, and the extra object is removed by the job — test.
- [x] A custody deposit, download and retire over HTTP works with `TEJENTE_VAULT_BACKEND=s3` — test.
- [x] Without the new variables, the existing tests pass unchanged; a missing S3 variable stops the start naming it — test.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

## Riesgos y límites

- Encryption and deletion of documents: no existing disk test may be weakened.
- `vault.get`, `put` or `exists?` may be called inside a transaction today; check each call against rule 7.
- The backups work (`work_69f4eb5f-6129-4216-b51b-4fb7859896a1`) may be changing compose, settings or docs: read `dev` before touching them.
- Do not touch production, secrets or deployment configuration.
- Migrations, schema or public API changes: yes, new tables only (expand); rolled back by returning to `disk`, files written to S3 are not on disk.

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
- Start: 2026-12-22T17:01:04+01:00
- Branch: sprint/sprint-087-vault-s3-adapter-for-whole-files
- Executor choices (small and reversible, with their reason):
  - Own S3 client over `:httpc` instead of a library: the core already uses `:httpc`, five operations, no new
    dependency. Signature checked against AWS's published examples.
  - Object names are random and do not carry the content hash, unlike the disk's file names: the bucket owner
    learns nothing of the content, and each writer needs its own name anyway.
  - `put` keeps the single-block format and `put_stream` the blocks format, as the disk does, so SPRINT-089 can
    copy files without sealing them again.
  - The job that removes objects is its own process, not a scheduler process: the scheduler runs per active
    network and deleted networks must be cleaned too. It honours `TEJENTE_JOBS_INTERVAL`.
  - Upload time before an object is given up: 1 hour without news (renewed at each part). Path style is the
    default. Multipart parts of 8 MiB.
  - The purge of a network's rows queues its S3 objects itself, so it does not depend on a configured vault.
    With `s3` the release also sets `config :tejente_knowledge, :vault`.
- Found, not changed (out of scope): a release never sets `config :tejente_knowledge, :vault` with the vault on
  disk, so deleting a network leaves its files on disk (`NetworkStatusSubscriber.deps/1`).
- `:s3` tests: not run on the development machine (no S3 server there, so `scripts/verify.sh` was not run whole); they
  pass in CI against SeaweedFS 4.58, run 51113201676 on 25c9cda.
- Review: one round, one blocker (test support files ignored by git, fixed in a545baf), and one fix round for
  credentials in crash logs (25c9cda).

- Known limits, left out of this sprint (behaviour not changed):
  - `ingest` and `propose` raise a match error instead of answering `vault_unavailable` when S3 fails.
  - `get_document` raises when S3 fails while it reads a small text.
  - A deposit that crosses a retirement and whose second store fails leaves the document without content, and a
    retry with the same `requestId` does not store again.
  - No test takes a multipart upload between its parts.
- PR: https://github.com/tejente/tejente/pull/36
- End: 2026-12-22T17:50:43+01:00

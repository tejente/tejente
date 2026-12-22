---
id: SPRINT-088
title: Uploads in parts over S3, shared by several instances
slug: vault-s3-several-instances
status: running
priority: 29
created_at: 2026-12-22
depends_on: [SPRINT-087]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [vault, custody, storage, s3, scaling]
---

# SPRINT-088 — Uploads in parts over S3, shared by several instances

## Objetivo

Two or more servers on the same database and bucket serve custody as one: the parts of a file may reach any of them, and each downloads what another stored.

## Contexto

- Case `case_38ac6752-30cb-4d90-9b62-dcef2b8c9d5b`, planning work `work_2ca2f08d-3126-40c3-b92c-d4755eb7e9d9`. Code read at `dev` 71e07a5; read what SPRINT-087 merged.
- Parts are kept by `stage_*` on local disk (`<network>/.stage/`, CU23) and swept by `expire_documents` and when a part starts.
- `TejenteWeb.TransferGate` is a process of one node: it limits large transfers (CU22) and refuses a second completion of the same upload (409) only on that node.
- `CustodyPlug` receives parts and completes; links are signed, so any instance with the same `SECRET_KEY_BASE` accepts them.

## Alcance

### Dentro

- [ ] With `s3`, `stage_open/write/close/abort/parts/stream/drop/sweep` keep the parts in the bucket, encrypted as on disk (a new salt and key each time a part is written). A local temporary file while a part is received is allowed and removed.
- [ ] With `s3`, `TEJENTE_VAULT_DIR` is no longer required.
- [ ] One completion of an upload at a time across instances, without holding a database transaction open during the calls to S3 (a claim row with expiry, or equivalent): the second gets 409 `completing`, and a dead instance's claim expires.
- [ ] A sweep never removes the parts of an upload that is being completed or written.
- [ ] Docs: what several instances need (same database, bucket, `TEJENTE_VAULT_KEY`, `SECRET_KEY_BASE`, public URL) and that the transfer limit is per instance.
- [ ] Audit of other state held by one node (`PubSub` without clustering, the `listen` waiting registry, program slots, anything else found): written in the final report as a list of follow-up works, not fixed here.

### Fuera

- Fixing what the audit finds.
- Clustering the nodes, load balancer or deployment configuration.
- Changing limits or the transfer link formats.
- The copy from disk (SPRINT-089).

## Plan de implementación

1. Tests of staging in the shared suite against S3; see them fail.
2. Implement the stage callbacks and the sweep.
3. Cross-instance completion claim, with its tests.
4. Two-instance test and docs.

## Decisiones ya tomadas

User, 2026-12-22:
- Several instances is the goal of the case.
- Single-server assumptions outside the vault are recorded as separate works.
- Merge automatically with green tests.

Planner (correct if wrong): the transfer limit stays per instance, since the memory it protects is per instance.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A test with two servers (separate local directories and `TransferGate`s, same database and bucket) sends parts to both, completes on one and downloads from the other; the sha256 matches.
- [ ] The same test: two completions at once on different servers give one document, and the other answers 409 or the same document — test.
- [ ] A completion claim left by a killed process expires and the upload can be completed — test.
- [ ] Abandoned parts older than the link life are removed from the bucket; recent ones stay — test.
- [ ] A raw part in the bucket contains no plaintext — test.
- [ ] The existing custody part tests pass on disk unchanged.
- [ ] The final report lists the single-node state found, each with file and effect.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

And with two containers behind the same database and bucket, one upload in parts; if it cannot be run, report it as not verified.

## Riesgos y límites

- A part held in memory whole would break CU21 for large files.
- Do not touch production, secrets or deployment configuration.
- Migrations, schema or public API changes: a new table for completion claims if chosen (expand only).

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
- Start: 2026-12-22T19:47:17+01:00
- Branch: sprint/sprint-088-vault-s3-several-instances

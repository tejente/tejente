---
id: SPRINT-088
title: Uploads in parts over S3, shared by several instances
slug: vault-s3-several-instances
status: done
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

- [x] With `s3`, `stage_open/write/close/abort/parts/stream/drop/sweep` keep the parts in the bucket, encrypted as on disk (a new salt and key each time a part is written). A local temporary file while a part is received is allowed and removed.
- [x] With `s3`, `TEJENTE_VAULT_DIR` is no longer required.
- [x] One completion of an upload at a time across instances, without holding a database transaction open during the calls to S3 (a claim row with expiry, or equivalent): the second gets 409 `completing`, and a dead instance's claim expires.
- [x] A sweep never removes the parts of an upload that is being completed or written.
- [x] Docs: what several instances need (same database, bucket, `TEJENTE_VAULT_KEY`, `SECRET_KEY_BASE`, public URL) and that the transfer limit is per instance.
- [x] Audit of other state held by one node (`PubSub` without clustering, the `listen` waiting registry, program slots, anything else found): written in the final report as a list of follow-up works, not fixed here.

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

- [x] A test with two servers (separate local directories and `TransferGate`s, same database and bucket) sends parts to both, completes on one and downloads from the other; the sha256 matches. *Passed in CI run 51151104339 on 7e5f54c, against SeaweedFS (`custody_two_servers_test.exs`, CU32).*
- [x] The same test: two completions at once on different servers give one document, and the other answers 409 or the same document — test. *Passed in CI run 51151104339 on 7e5f54c, against SeaweedFS (same file, CU31).*
- [x] A completion claim left by a killed process expires and the upload can be completed — test. *Passed in CI run 51151104339 on 7e5f54c, against SeaweedFS with `kill -9` of the second VM (same file, CU31).*
- [x] Abandoned parts older than the link life are removed from the bucket; recent ones stay — test. *Passed in CI run 51151104339 on 7e5f54c, against SeaweedFS (`s3_vault_parts_test.exs`, `vault_suite_test.exs`).*
- [x] A raw part in the bucket contains no plaintext — test. *Passed in CI run 51151104339 on 7e5f54c, against SeaweedFS (`custody_two_servers_test.exs`, CU32; `s3_vault_parts_test.exs`).*
- [x] The existing custody part tests pass on disk unchanged. *Passed on disk; only the memory measurement of one test and the shared setup changed.*
- [x] The final report lists the single-node state found, each with file and effect. *Listed below.*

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

### Choices taken by the executor (each the narrowest and most reversible)

- The truth about parts is PostgreSQL (`vault_parts`), not the listing of the bucket: one statement changes a
  part, a failing S3 cannot look empty, and no listing has to be paginated (ADR-105).
- A part sent again is a new object; the replaced one is removed an hour later, so a running completion ends.
- The sweep takes at most 100 uploads a pass; the cleaner at most 50 batches per network a run.
- The claim lasts 60 s (`custody_claim_seconds`), renewed every third of it. It is also used with `disk`;
  `TransferGate.exclusive` stays as the refusal inside one server, so `disk` behaves as before.
- `S3` got its own streaming `PUT` of a file; no dependency added.
- The memory test now measures the server's processes and their binaries instead of the whole VM, with a
  bound below one part (stricter than before). Checked to fail when a part or the file is held whole.
- Parts that a server with `s3` kept on its disk before this change are not moved: completing names the
  missing parts and they are sent again; what is left in `TEJENTE_VAULT_DIR/.stage` is removed by hand.

### State one server keeps to itself (audit, not fixed: follow-up works)

From reading the code; none was reproduced with two servers by the executor (the reviewer confirmed the two
webhook entries of high severity). Paths are under `tejente/apps/`.

| Severity | Where | Effect with two servers and no clustering |
|---|---|---|
| High | `tejente_web/application.ex` `restore_webhooks`, `mcp/router.ex` events; `phantom_mcp` `Event.Webhook.Delivery` registers in `Group` | Each server that starts delivers every stored webhook subscription: events are posted more than once. |
| High | Same | A refresh with a rotated secret on server B starts a second delivery while A keeps signing with the old secret, and A can write the old one back. |
| High | Same | `events/unsubscribe` on a server that does not run the delivery deletes the row but does not stop the other one, which writes the row back when it saves its cursor or a refresh. |
| Medium | `tejente_web/application.ex` `Phoenix.PubSub`, `pub_sub_relay.ex` `handle/1` | The outbox delivers a domain event to one server, which broadcasts only to itself: LiveViews on the others do not refresh for members, roles, areas or network settings. Knowledge changes do reach all (`EventNotifier`, `NOTIFY`), so `listen` works. |
| Medium | `tejente_web/endpoint.ex` `/live` `longpoll` | A client that falls back to long polling needs sticky sessions, or its LiveView does not hold. |
| Medium | `tejente_accounts/users/infrastructure/login_throttle.ex` | Wrong passwords are counted per server: the real limit is multiplied (already said in AUTH18). |
| Low | `tejente_web/listen_plug.ex`, registry `ListenWaits` | The 3 waiting requests per key are 3 per server. |
| Low | `tejente_web/transfer_gate.ex` | `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` is per server (decided in this sprint). |
| Low | `tejente_web/diagrams/limiter.ex`, `tejente_knowledge/.../program_slots.ex` | Two renders and two external programs per server; each protects its own machine. |
| Low | `phantom_mcp` `Event.Webhook` (ETS `Verified`) | Each server verifies an endpoint again and counts its own verifications per host and minute. |
| Low | `tejente_knowledge/infrastructure/pending_trays/listener.ex` | Every server wakes for the same changes: the trays are computed more than once (each tray has a database lock). |
| Low | `tejente_web/application.ex` `ensure_system_skills`, `boot.ex` | Every server runs the boot tasks; two starting at once were not tried. |
| Blocks `disk` | `tejente_knowledge/.../disk_vault.ex` `:global.trans(..., [node()])` and its folder | With `disk` several servers are not supported; this needs `s3`. |

Looked at and shared already: scheduler and role expiry (advisory locks), outbox consumers (`SKIP LOCKED`),
PIN and client registration limits (database), sessions (signed cookie), migrations at start (advisory lock).

The check with two containers on one database and bucket was **not verified** (no Docker on the executor's
machine). The two-server test uses two VMs on one machine.

### Known limits (from the second review, not fixed)

- A request that passed the check of its link (`standing`) just before its network was deleted can still
  announce a part after the purge: a window of milliseconds.
- Another user of the same machine can create `tejente-parts-<uid>` first in the shared temporary directory:
  the folder is then refused and receiving parts fails until it is removed.

- Orchestrator: PR https://github.com/tejente/tejente/pull/39. First review: three blockers (part objects orphaned by races with a
  retirement, a completion or the deletion of a network), fixed in aedf738; second review of c03f1db: no blockers.
  6f2a7c2 (lock order of the deletion of a network) came after it and was read by the orchestrator.
  The check with two containers is still not verified.
- PR: https://github.com/tejente/tejente/pull/39
- End: 2026-12-22T20:47:50+01:00

---
id: SPRINT-102
title: "Fix: a failure of S3 gives a clear answer and never loses a content"
slug: fix-s3-failures-answer-vault-unavailable
status: done
priority: 38
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [bug, vault, s3]
---

# SPRINT-102 — Fix: a failure of S3 gives a clear answer and never loses a content

## Objetivo

When S3 fails in the middle of an operation, the caller gets an answer that says to try again, not an internal error, and no document is left without its content.

## Contexto

- Found while running SPRINT-088 and SPRINT-089, by reading the code at `dev` 83e820b. Paths under `apps/tejente_knowledge/lib/tejente/knowledge/`.
- `ingest/application/ingest.ex` (`store/3`) and `claims/application/propose.ex` (`build_source/3`) match `{:ok, _} = d.vault.put(...)`: an `{:error, _}` is a `MatchError`, which `Context.run` does not turn into an answer.
- `documents/application/get_document.ex` reads a small text inside `body/3` (`Enum.join(stored.stream)`). `S3Vault.open` is lazy, so the request to S3 happens there, and its failure raises instead of giving `content_unavailable`.
- `documents/application/deposit.ex` stores, commits and stores again, because a retirement of the same content may have shredded it meanwhile. If the second store fails the document is already recorded: the caller is told `vault_unavailable`, and if the retirement did happen the document has no content. `CompleteUpload` has the same order.
- `ingest` and `propose` store only once, so the same crossing with a retirement leaves them without content even when S3 works (ADR-108, consequences).
- Precedent: `Deposit.store/3` already answers `vault_unavailable`.

## Alcance

### Dentro

- [x] `ingest` and `propose` answer `vault_unavailable` when the vault cannot store, and record nothing.
- [x] `get_document` answers `content_unavailable` when a small text or a link cannot be read, and does not count a download.
- [x] A retirement that crosses with a store never leaves a document or a claim without its content, in the four use cases: `ingest`, `propose`, `Deposit`, `CompleteUpload`.
- [x] Trying again with the same `request_id` after one of these failures ends with the content stored and one single record.
- [x] SPEC with new R-ids; ADR-108 updated if its list of cases changes.

### Fuera

- Downloads that fail when part of the file was already sent.
- Automatic retries against S3, queues or a second bucket.
- Imports (`run_imports`), which already fail and are tried again.

## Plan de implementación

1. A vault for tests that fails at the call a test chooses. Reproduce each case, seen red.
2. `ingest`, `propose` and `get_document`: the errors.
3. The crossing with a retirement in the four use cases, one shared helper if it fits.
4. The same cases on `S3Vault` with the S3 of CI or its stub.

## Decisiones ya tomadas

- Existing error codes: `vault_unavailable` to store and `content_unavailable` to read. No new ones.
- No call to S3 inside a transaction that holds locks (rule 7 of `tejente/CLAUDE.md`).
- The fix is valid for the disk vault too: the use cases do not know which one they have.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] `ingest` and `propose` with a vault that fails answer `vault_unavailable`, with no row and no event written — tests.
- [x] `get_document` of a small text with S3 down answers `content_unavailable` and the downloads do not change — test on `S3Vault`.
- [x] A retirement between the store and the record, in the four use cases: the content can be read afterwards — tests.
- [x] The second store of `Deposit` and `CompleteUpload` fails, and the call is repeated with the same `request_id`: one version, readable content — tests.
- [x] MCP and HTTP give the error with its code and no internal detail — tests at the edge.

## Verificación

```bash
cd tejente
scripts/verify.sh
mix test --include outbox_e2e
```

The S3 tests run in CI. Without S3 at hand, `TEJENTE_TEST_S3=off` leaves them out: say so in the PR.

## Riesgos y límites

- Saved idempotency can answer a repeated call without storing the content again: that path needs its own test.
- Do not weaken the order that avoids orphan objects (ADR-102, ADR-105).
- Migrations, schema or public API changes: no migration expected; two operations give a known error code where they gave an internal error.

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
- Start: 2026-12-23T18:16:44+01:00
- Branch: sprint/sprint-102-fix-s3-failures-answer-vault-unavailable

### SPRINT-102, evidence (executor)

Branch in fact: `sprint/sprint-101-fix-network-delete-leaves-disk-files` (one branch and PR for 101 to 103).
Commits 120819f, f7d9ebb, 8df1aa3.

- Mechanism: no store after the commit; the record is written under the vault lock only if `exists?` says the
  content is there, and it is stored again once otherwise (`Shared.Application.VaultStore`, ADR-111).
- Seen red on the old code: 28 of 36 knowledge cases and 4 of 4 edge cases. Those that passed there hold what
  already worked (deposit and completion stored twice, a shredded content).
- Criteria 1 to 4: `vault_failures_test.exs` and `vault_failures_s3_test.exs` (real SeaweedFS). Criterion 1 has
  one nuance: `ingest` of a file it reads deposits it first; when only its own later store fails, that deposit
  stays (CU33).
- Criterion 5: `tejente_web/test/tejente_web/mcp/vault_failures_test.exs`. The single upload link keeps its 422
  for a refused deposit, with the code `vault_unavailable`.
- `tejente_knowledge`, whole suite: 2529/2530; the one failure was the TX1 test double lacking `exists?/2`
  (production code unchanged afterwards); it and the new files then passed, 41 tests.
- `tejente_web` (custody, ingest, documents, transport, vault, write and work tools, member_tool): 177 passed.
- Format, compile with warnings as errors, credo on the changed files and `verify_boundaries.sh`: clean.
- Not run here: `scripts/verify.sh` and the `outbox_e2e` suite (once, at the end of the three sprints).

#### Fix round 1 (after review, on top of c34245b)

1. Disk reads raise `VaultReadError` (also used by S3) and `get_document` answers `content_unavailable`:
   `vault_failures_disk_test.exs`, "CU35 ...", red before.
2. Disk writes (`put`, `put_stream`, parts) answer `{:error, reason}`, log it and leave nothing half kept:
   `vault_failures_disk_test.exs`, "CU33 ...", red before.
3. The `ingest` second-store case now reaches `ingest`'s own store (`puts() == 2`); the old shape fails it.
4. "CU34 each of the four records its content under the vault lock": red without the lock in `ingest`,
   `propose` or `Deposit.commit` (the one `CompleteUpload` uses).
5. CU35 says which streamed downloads count; `vault_failures_s3_test.exs` pins the one counted with S3 down.

`tejente_knowledge` whole suite on the final code: 2540 passed, 2 excluded. `tejente_web` (custody, vault,
transport, member_tool): 100 passed, `outbox_e2e` excluded. Format, compile, credo, boundaries: clean.
- End: 2026-12-23T18:54:30+01:00

#### Fix round 2 (after review, on top of af6fdf7)

1. Round 1 regression, disk only: `put_stream` answered for the `VaultReadError` of its own source, so a
   damaged part said `vault_unavailable`. Only file errors are rescued around a write now, and
   `VaultReadError` only around the read of the record already kept. "CU35 a damaged part asks to send the
   parts again, and sending them again works" and "CU35 a part the disk does not give ...", red before.
2. `history`, `Source.read!` and the skill package rescue it: `copy: false` and `content_unavailable`. "a
   record the disk does not give (CU35, disk)", three tests, red before.
3. The log line of a failed disk write names the path. "CU33 the log of a failed write says which path and
   why", red before. The line of the system check still carries the reason only; the path is in the line
   of the vault.
4. "CU23 a record that fails after the content took its name takes the content with it"
   (`vault_blocks_test.exs`): red without the `File.rm` of `commit_new`.
5. `put` removes the `.bin` it wrote when the record then fails. "CU33 a content written over a record whose
   content is gone does not stay without its record", red before.

`tejente_knowledge` whole suite: 2548 passed, 2 excluded. `tejente_web` (vault, custody, transport, skills,
history, ingest, member_tool files): 164 passed, `outbox_e2e` excluded. Format, compile, credo,
boundaries: clean.

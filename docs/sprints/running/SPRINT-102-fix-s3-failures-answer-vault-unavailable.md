---
id: SPRINT-102
title: "Fix: a failure of S3 gives a clear answer and never loses a content"
slug: fix-s3-failures-answer-vault-unavailable
status: running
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

- [ ] `ingest` and `propose` answer `vault_unavailable` when the vault cannot store, and record nothing.
- [ ] `get_document` answers `content_unavailable` when a small text or a link cannot be read, and does not count a download.
- [ ] A retirement that crosses with a store never leaves a document or a claim without its content, in the four use cases: `ingest`, `propose`, `Deposit`, `CompleteUpload`.
- [ ] Trying again with the same `request_id` after one of these failures ends with the content stored and one single record.
- [ ] SPEC with new R-ids; ADR-108 updated if its list of cases changes.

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

- [ ] `ingest` and `propose` with a vault that fails answer `vault_unavailable`, with no row and no event written — tests.
- [ ] `get_document` of a small text with S3 down answers `content_unavailable` and the downloads do not change — test on `S3Vault`.
- [ ] A retirement between the store and the record, in the four use cases: the content can be read afterwards — tests.
- [ ] The second store of `Deposit` and `CompleteUpload` fails, and the call is repeated with the same `request_id`: one version, readable content — tests.
- [ ] MCP and HTTP give the error with its code and no internal detail — tests at the edge.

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

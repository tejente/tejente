---
id: SPRINT-113
title: Leave no row of a deleted network
slug: no-rows-of-a-deleted-network
status: done
priority: 60
created_at: 2026-12-24
depends_on: [SPRINT-112]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, networks, privacy]
---

# SPRINT-113 — Leave no row of a deleted network

## Objetivo

When a network is deleted, no write that was under way leaves rows of it in the knowledge database, and the
rows that earlier deletes left are removed. For whoever deletes a network and expects its data to be gone.

## Contexto

TN10 promises that `delete_network` leaves no row. A write checks the status of the network once, at its
start (`Context.resolve!`, `writable!`), and nothing checks it again when it records. SPRINT-112 (TN12) closed
this for the files and left the rows out.

Reproduced on the code of SPRINT-112 with a temporary test, real transactions and the real delete:

| Write | Delete arrives | Answer | Rows left |
|---|---|---|---|
| `propose` without a file | before its transaction | `published` | events, idempotency, claims, claim_states, vector_index, lexical_index, pending_changes |
| `propose` without a file | with its transaction open | `published` | the same |
| `ingest`, `mode: pre_extracted` | before its transaction | `queued` | events, idempotency, import_jobs, pending_changes |
| `ingest`, `mode: pre_extracted` | with its transaction open | `queued` | the same |
| rejected `propose` (saved outside a unit of work) | before the save | `rejected` | idempotency |

With a prototype of the decision below, the first four left nothing: before the transaction the answer was
`not_found`; with it open, the delete waited and then removed the rows. The save of an idempotency record,
run through the prototype after the delete, was refused.

- Previous decision to respect: ADR-004/005/031 (locks and network scope), ADR-111, TN5, TN10, TN12.

## Alcance

### Dentro

- Every tenant write of `knowledge` (unit of work or single statement) is refused once the network is `deleted`.
- The delete waits for the writes under way before it removes the rows.
- The event consumers that write for a network already deleted finish without an error.
- The rows left by earlier deletes are removed once, only for networks whose status is `deleted`.
- New requirement TN13 and an ADR.

### Fuera

- The `networks` and `accounts` contexts, `suspended` networks (a write under way may still finish), reads.
- The delete crossing a resume or suspend in `networks`, noted in the review of SPRINT-112.
- The three flaky tests.

## Plan de implementación

1. Tests first, seen red: the crossings of the table, a single statement, and the consumers.
2. A shared advisory lock per network, taken when a tenant transaction for a write starts, before any area
   lock; then, in a LATER statement, the status is read. `deleted` fails with `not_found`.
   - `EctoUnitOfWork.in_areas/3` for units of work, the transaction of its own of `EctoTrayStore`, and any
     insert outside one. Updates and deletes do not need it: they cannot leave a row (see the record).
   - To add few round trips, take the lock in the statement of `enter!/1`, which already runs.
3. `RecordNetworkStatus` to `:deleted`: exclusive lock and update in one transaction, committed BEFORE the purge.
4. An explicit way to write for a deleted network, used only by: the record of the status, `EctoNetworkData.purge`,
   `S3Vault.purge` (it goes through `atomically`) and the job that empties `vault_deletions`.
5. `MemberRemovedSubscriber` and `AreasChangedSubscriber`: `not_found` of a deleted network is done, not a failure.
6. Removal of the old rows: `PurgeNetwork` at the start of the server for each network whose status is
   `deleted` and has something left.
7. SPEC (TN13), ADR, `SPEC_INDEX`, and the "not covered" sentence of TN12 removed.

## Decisiones ya tomadas

- The lock and the read are two statements: with one, READ COMMITTED could read the status from before the wait.
- Order of locks: network, then areas, then `vault_parts`. The record of the status takes only the first.
- The purge takes no exclusive lock: once `deleted` is committed under it, no write can be under way.
- No external call under the lock (rule 7): it lives inside the transactions that already exist.
- Rejected: removing the rows periodically (they exist until then, and it hides the wrong `published`), and
  a check without a lock (it does not cover an open transaction). `FOR SHARE` on the status row also works and
  was cheaper than the unoptimised prototype, but does not protect a network with no status row and writes that
  row's header on every write.
- Nothing is removed for a network whose status is not `deleted`; a missing row counts as `active`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] TN13: the five crossings of the table leave zero rows in every table of `TenantGuard.tables()` except
      `network_status` and `vault_deletions`; the write answers `not_found` when the delete came first — how it is
      checked: a test with real transactions, red before the change.
- [ ] A write with its transaction open makes the delete wait, and both end — how it is checked: two-process test.
- [ ] `renew`, `claim`, `adopt` and `put` of an event subscription leave no row of a deleted network — test.
- [ ] `MemberRemoved` and `AreasChanged` for a deleted network answer `:ok` and write nothing — test.
- [ ] Deleting with files on disk and on S3 still leaves no file, and a purge that failed is repeated with the
      delivery — the TN10 and TN12 tests, unchanged.
- [ ] The removal at the start empties the rows of a `deleted` network and changes none of an `active`, a `suspended`
      or an unrecorded one — test comparing the counts of every tenant table.
- [ ] Two writers of different areas of one network do not wait for each other — test.
- [ ] The cost of an empty unit of work before and after is recorded, at most 25% more — measured with the same
      script on the same machine.

## Verificación

```bash
mix test --stale
mix format --check-formatted
mix credo --strict
scripts/verify.sh
```

## Riesgos y límites

- What could break: a legitimate write for a deleted network left out of step 4 would make the purge fail and be
  retried until its delivery is dead. A consumer left out of step 5 does the same (reproduced: `MemberRemoved`
  raises with the prototype).
- Cost: the prototype added about 1.1 ms to the 2.7 ms of an empty unit of work (two more statements), on a
  development machine.
- The delete waits for the longest transaction under way, and the new writes of that network wait behind it.
- During a rolling deploy, the old version does not take the lock: the window stays open until it stops.
- Tests in the sandbox hold their locks until they end: async tests that delete a network need their own id.
- What must not be touched: data of a network that is not `deleted`; no trial on a real installation.
- Migrations, schema or public API changes: no. The removal of the old rows cannot be undone; a backup keeps them.

## Registro de ejecución

- Start: 2026-12-24, in the session of SPRINT-112, on the user's word; nothing pushed until they confirm.
- Branch: `sprint/sprint-113-no-rows-of-a-deleted-network`, on top of the one of SPRINT-112
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers:
  - Changed from the plan: `renew`, `claim` and `adopt` are updates. One that crosses the purge waits for the
    row or finds none, so only inserts are guarded; `put` is one.
  - Changed from the plan: the old rows are removed at every start, not once, which also covers the release
    before this one during a rolling deploy.
  - Added: the AI budget of a network is guarded.
  - Red: `delete_network_rows_test.exs` 1/10 passed, `boot_test.exs` 2/3. Green: 10 and 3.
  - Review 1 (five blockers, all fixed): two contract tests of the status broken by making `deleted` final in
    the SQL (taken back, the contract is as it was); the copy and the removal of a disk vault failed when a
    network was deleted meanwhile; parts of uploads were not refused; the cost was 28% over an empty unit of
    work (the status now goes in a statement that was already there); the test of the removal at the start
    looked at one table (now at all).
  - Cost of an empty unit of work, four rounds of 2,000: before 2272, 2498, 2327, 2287 us; after 2458, 2346,
    2403, 2343 us (2%).
- PR: https://github.com/tejente/tejente/pull/50
- End: 2026-12-24T08:57:55+01:00

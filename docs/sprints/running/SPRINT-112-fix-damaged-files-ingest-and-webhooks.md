---
id: SPRINT-112
title: "Fix: damaged files leave a log line, ingest refuses a mixed request and two webhook windows close"
slug: fix-damaged-files-ingest-and-webhooks
status: running
priority: 40
created_at: 2026-12-23
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [bug, vault, ingest, webhooks]
---

# SPRINT-112 — Fix: damaged files leave a log line, ingest refuses a mixed request and two webhook windows close

## Objetivo

Whoever runs the server finds out that a stored file cannot be read, `ingest` explains a request that asks for two incompatible things, and a webhook is neither stopped just after a subscribe nor posted to once expired.

## Contexto

Four confirmed bugs of the muse network, area `bugs`. Each case has the reproduction in the work of its phase `sospecha`. Code read at `dev` 2feea64.

| | Case | Planning work | Severity |
|---|---|---|---|
| A | `case_912727c7-630f-434f-a5a0-8103cfc460fa` | `work_61f4f5ef-a948-453e-8fd2-898775de88b7` | high |
| B | `case_05c46699-6f09-4dfc-b392-3b396a3d7db0` | `work_2441aebd-ca0d-444a-a3ed-71a6af612df1` | medium |
| C | `case_1aa19bd8-1546-43e6-8996-651a60f03c1b` | `work_5395d760-cc66-450d-bd05-3ea0fdbc6e4d` | medium |
| D | `case_0c35d922-bdb0-44eb-be97-71561a7ee680` | `work_ee9035b3-c5b2-4c7b-bd42-cd3690f2b3ce` | low |

- **A.** Since SPRINT-102 a `VaultReadError` becomes an answer and nothing is logged. In `apps/tejente_knowledge/lib/tejente/knowledge/`: `documents/application/{get_document,source,complete_upload}.ex`, `history/application/history.ex`, `skills/application/support.ex`; and `apps/tejente_web/lib/tejente_web/custody_plug.ex` (`first/1`). Reproduced with a changed byte in the `.bin` for `get_document`, `history` and `ingest` of a document; the others were only read.
- **B.** `ingest/application/ingest.ex`: `store/3` keeps nothing with `mode: :pre_extracted` and gives `nil`; `custody/5` then reads `stored.ref`: `BadMapError`, with `extract: false` and with `document_state: :draft`. Nothing is recorded.
- **C.** `apps/tejente_web/lib/tejente_web/mcp/deliveries.ex`, `run/2`: the local deliveries are read before the rows, and the rows in backoff without a delivery are released. A subscribe in between is answered as done and its row released, because `EventSubscriptions.release/3` looks at the owner and not at the generation. The delivery stops and waits out the backoff, up to 32 rounds.
- **D.** Same file: `{:renewed, ...}` queues every row held, the expired ones too, before `ended?/3` removes them. Seen only with the delete delayed 1 s: the pending event was posted. An expiry while the server is stopped is handled well: the row is removed and nothing is posted.

## Alcance

### Dentro

- [x] A: a stored content that cannot be read leaves one warning in the server log, in every place listed above, on disk and on S3.
- [x] B: `mode: pre_extracted` with `extract: false` or with a draft is refused with a violation that says what to change.
- [x] C: a round never releases a row that was subscribed after the round read it, and a subscribe clears the backoff of its row.
- [x] D: an expired subscription is never started.
- [x] E: whether the folder of a deleted network can appear again is demonstrated or ruled out through the real use cases (`case_7d6cd8bd-cec7-493e-8124-458e9da1edf7`, a suspicion); fixed only if it is real.
- [x] SPEC: IN8, CU35, MC28 and the new behaviour, with new R-ids where one does not fit; ADR-112 where it describes the release and the start.

### Fuera

- A periodic check of every stored file, a notice on a screen or by mail.
- A file sent with `pre_extracted` and no `extract: false` is ignored today: that does not change here.
- The "try again" of several refreshes of one webhook at once: not reproduced in 105 requests.
- Spreading webhooks among servers, and any change to `phantom_mcp`.

## Plan de implementación

1. A: tests that damage a file and capture the log, seen red; then the warning, written in one shared place if it fits.
2. B: tests of both combinations, at the use case and over MCP, seen red; then the violation in `validate/4`, and the description of the tool if it needs it.
3. C: test with the release held back while a subscribe arrives, seen red; then release by id and generation, skip the ids with a request under way, clear the backoff.
4. D: test with the delete held back, seen red; then leave expired rows out of the queue and check the expiry again when the start reads the row.
5. E: a write that ends after the purge of its network, through the use cases and the parts of an upload; if it is real, the fix.

## Decisiones ya tomadas

User, 2026-12-23:
- The severities above, and the four fixes together in one sprint.
- "All the bugs" are fixed locally, so E joins this sprint. Nothing is pushed and no PR is opened until the user confirms.
- B is refused, on Claude's recommendation: the caller asks for two incompatible things.

Settled while planning:
- The log line has the reference and the reason (`cannot_open` or `unavailable`), never content, keys, file names or the person. The answer to the caller does not change.
- One line per failed read: where the S3 vault already logs its own failure, no second one.
- B is a violation (`status: rejected`), like the other rules of `ingest`, with a new code; the idempotency and the no leak rules stay as they are.
- `mcp/events_test.exs` passes without being edited.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A: with a damaged file, `get_document`, `history`, `ingest` of a document, the package of a skill, a part of an upload and a download by link give today's answer and exactly one warning with the reference and the reason, and without the content — tests with captured log.
- [x] A: a read that fails on S3 leaves one line, not two and not none — test on the S3 vault or its stub.
- [x] B: `pre_extracted` with `extract: false`, and with a draft, answer `rejected` with the new code and write no document, claim, job or event other than the saved answer — tests at the use case and over MCP.
- [x] B: `pre_extracted` alone, `extract: false` alone and a draft alone work as before — the existing IN8 tests pass unchanged.
- [x] C: a subscribe that crosses the release of its row keeps its delivery, and an event published afterwards is posted without another round — test in `webhooks_two_servers_test.exs`.
- [x] D: a held and expired subscription with a pending event posts nothing, with the delete held back, and its row is removed — test in the same file.
- [x] E: a test with the real purge crossing a deposit, a part and a completion shows no file left, or the reason why it cannot happen is written down — test or reasoning with file and line.
- [ ] The new tests of C and D pass 10 times in a row — output in the PR.
- [ ] Each test of A, B, C and D fails on the code before the fix — output in the PR.

## Verificación

```bash
cd tejente
mix credo --strict     # the whole project, not only the changed files
scripts/verify.sh      # includes outbox_e2e; needs the db and s3 containers
```

## Riesgos y límites

- C and D touch who delivers each webhook: a wrong guard could leave a row without a server or with two. The tests of MC26 to MC29 pass unchanged.
- A damaged file that is read often repeats its warning: accepted.
- The library allows 10 verifications a minute to one host: the test file already clears that counter.
- No migration expected. Public behaviour changes only in B, from an internal error to an explained refusal.
- The bug workflow closes its last phase when the fix is in production, not when it is merged.

## Registro de ejecución

> Filled in by the orchestrator/executor. Do not edit by hand while planning.

- Rama: sprint/sprint-112-fix-damaged-files-ingest-and-webhooks (local; nothing pushed, by the user's order).
- PR: none until the user confirms.
- Commits: 79c6fb1 (A), 3c9e24b (B), d5bcc1f (C), 626ebc5 (D), ef8d1cb (E), e5df73d (A, follow-up).
- Resultado de verificación: format, compile with warnings as errors, `mix credo --strict` (whole project),
  `scripts/verify_boundaries.sh` and `mix ddd.check_migrations` clean; `mix test --stale` in place of the whole
  suites (user, during the sprint), `member_tool_test.exs` by name; the six new tests of C and D 10 times in a
  row. `scripts/verify.sh` not run by the executor. The two criteria left unticked ask for the output in the PR:
  the runs were made (red before each fix, ten green), and the output has to be copied there when it is opened.
- Decisiones tomadas durante la ejecución:
  - A: one helper, `VaultRead`; `Logger` added to the boundary of `Shared.Application`. No line for a content
    that is kept and not given whole. `list_expired` of the disk vault still skips an unreadable record in
    silence: nothing calls it. Not covered: a streamed download that breaks after its first block, and an
    import already queued (`run_imports`, its job keeps the error).
  - C: the same crossing was in the removal of expired rows; it now removes only what is still expired.
  - E: real, on disk and on S3 (files and rows of a deleted network, and a late part). Fixed for the files
    (TN12). Left: a record whose transaction is open while the delete removes the rows can leave rows.
- Start: 2026-12-23T22:35:10+01:00
- Branch: sprint/sprint-112-fix-damaged-files-ingest-and-webhooks

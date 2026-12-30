---
id: SPRINT-158
title: An idle network costs almost nothing
slug: idle-networks
status: done
priority: 44
created_at: 2026-12-29
depends_on: [SPRINT-155]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [performance, pending, scheduler]
---

# SPRINT-158 — An idle network costs almost nothing

## Objetivo

A network where nothing happens stops loading its whole configuration every few seconds.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `infrastructure/pending_trays/listener.ex` wakes a worker for each active network every 5 s, on every node. The worker loads the configuration (`Composition.load_config`, 8 queries) before looking whether there is anything to do: about 11 queries each time.
- The scheduled processes (17 since SPRINT-144) load it again, each one, for each network and tick of 60 s.
- By reading, about 260 queries a minute for each idle network. SPRINT-155 gives the real count.
- `load_config` reads the list of roles twice.

Respect ADR-073 (a poll every 5 s, a tray that failed is tried again), ADR-126 (the configuration is never kept for a request) and ADR-127 (turns of the processes).

## Alcance

### Dentro

- The poll asks first, in one query per network, whether there are changes waiting, trays not ready or trays whose next instant has passed. Only then is the configuration loaded.
- The processes of one tick share the configuration of each network, loaded once and dropped at the end of the tick. A process whose turn comes more than 30 s after it was loaded loads it again.
- `load_config` reads the roles once.
- New R-ids are the next free ones of the PF family (`docs/SPEC.md`, "Counters without loading"), indexed in `docs/SPEC_INDEX.md`.

### Fuera

- Keeping the configuration for requests, screens or MCP calls.
- How a tray is computed: SPRINT-159.
- Changing the intervals.

## Plan de implementación

Tests first in each step.

1. The question before loading; tests of each reason to work.
2. The shared configuration of a tick.
3. The double read of roles; update the counts of SPRINT-155.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Settled while planning, not asked: 30 s as the oldest configuration a scheduled process may use. Today it loads it when its turn comes, so access taken away just before could still count for up to 30 s in a notice.
- Settled while planning, not asked: a person reviews it, because it touches who receives notices.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The poll of a network with nothing to do makes one read of tables and loads no configuration — count test. **Evidence:** `query_counts_test`, row `idle poll of the trays`: 1 read, 5 statements; `idle_poll_test`: `load` is never called.
- [x] With a change, a tray not ready or an instant that has passed, the tray is computed at the same poll as today — one test for each. **Evidence:** `idle_poll_test`, one test for each, and one for a failed tray tried again; `TrayStore` contract in memory and in Postgres.
- [x] One tick of all the processes loads the configuration of a network once — count test. **Evidence:** `scheduler_shared_config_test` (18 real tickers, one load for each network) and `idle_network_test` in Postgres.
- [x] A configuration older than 30 s is loaded again, and one that failed to load is not shared — tests with a fake clock. **Evidence:** `scheduler_round_test`, fake clock: shared at 30 000 ms, loaded at 30 001; a load that raises or is killed is not shared.
- [x] A request made during a tick reads its own configuration — test. **Evidence:** `idle_network_test`: a member added in the middle of the round is in the configuration of the request.
- [x] The idle numbers of `docs/PERFORMANCE.md` are updated, before and after — reading it. **Evidence:** from 334 / 404 reads to 77 / 147, and from 860 / 1180 statements to 391 / 711 (2 / 12 areas).

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: a tray that is never woken. The hourly check (`pending_verify`) stays and would tell it.
- What must not be touched: `Mcp.ConfigCache` and the authorization of requests.
- Migrations: no. Public API: no change. Rollback: revert.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: `../tejente-sql-reads`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-155 to SPRINT-164, from the branch `perf/sql-reads`
- CI: not run
- Review: sprint-reviewer: four blockers (a configuration up to 30 s old decided things never tried again: external notices, subscribers, owners told once; and a false sentence in ADR-145), fixed in round 1 of 2 as one rule, `Deps.deciding`; reviewed again: no blockers
- Merge (commit): none
- Notes / blockers: For the person who reviews it: ADR-145 has the table of the 18 processes and which configuration each one decides with. The poll now computes a tray whose instant has passed, which before waited for a read or the hourly check. The tickers fall on the same instants, with the same interval; a tick that ends more than half an interval late skips to the one after. `--stale`: knowledge 3710, web 1519 and 1128 passed. Not run: S3, CI. The timing in a long-lived node was not measured
- Start: 2026-12-29T18:44:06+01:00
- Branch: perf/sql-reads
- End: 2026-12-29T19:35:34+01:00

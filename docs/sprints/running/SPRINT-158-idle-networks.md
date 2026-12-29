---
id: SPRINT-158
title: An idle network costs almost nothing
slug: idle-networks
status: running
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

- [ ] The poll of a network with nothing to do makes one read of tables and loads no configuration — count test.
- [ ] With a change, a tray not ready or an instant that has passed, the tray is computed at the same poll as today — one test for each.
- [ ] One tick of all the processes loads the configuration of a network once — count test.
- [ ] A configuration older than 30 s is loaded again, and one that failed to load is not shared — tests with a fake clock.
- [ ] A request made during a tick reads its own configuration — test.
- [ ] The idle numbers of `docs/PERFORMANCE.md` are updated, before and after — reading it.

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
- Start: 2026-12-29T18:44:06+01:00
- Branch: perf/sql-reads

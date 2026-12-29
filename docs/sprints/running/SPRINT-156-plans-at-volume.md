---
id: SPRINT-156
title: See the query plans with a large network
slug: plans-at-volume
status: running
priority: 49
created_at: 2026-12-29
depends_on: [SPRINT-155]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [performance, measurement]
---

# SPRINT-156 — See the query plans with a large network

## Objetivo

On demand, a script fills a large network in a container with limits, on this machine and without CI, and says how Postgres runs the real queries of the product, so an index is added only when its plan proves it is used.

## Contexto

From the review of the SQL reads that Ricardo asked for on 2026-12-29. Read in the code at `a66012d`; what is said here comes from reading, no time was measured. Line numbers may have moved.

- `scripts/seed_map_benchmark.exs` fills 100 000 claims in a database of its own ending in `_bench`, but leaves events, history and search indexes empty, and SPRINT-100 noted that it fails with `role_not_in_catalog`.
- **Row level security changes the plans.** Queries run as `tejente_app`, under the tenant policy. There, a condition whose operator is not leakproof cannot be used to enter an index. The Postgres mailing lists confirm it for `@@` (text search) and `&&` (arrays): see [GIST/GIN index not used with Row Level Security](https://www.postgresql.org/message-id/14241.1565725716@sss.pgh.pa.us) and [BUG #18941](https://www.postgresql.org/message-id/2692148.1748637435@sss.pgh.pa.us). Read in `pg_proc` of a Postgres 17.11 on 2026-12-29: `jsonb_contains`, `arraycontains`, `arrayoverlap`, `ts_match_vq` and `jsonb_object_field_text` are not leakproof; `texteq`, `int8gt` and `timestamptz_gt` are. So the GIN index of `lexical_index` is probably not used today, and a new GIN would probably be useless. No plan has been seen yet.
- The machine of Ricardo has 10 cores, 16 GB, Docker Desktop and OrbStack. Other sessions run their own Postgres on it, also on port 5436. CI uses the image `pgvector/pgvector:pg17`, and `docker-compose.yml` too.

## Alcance

### Dentro

- A seed in SQL for a `_bench` database: one large network and several small ones, with claims, search rows, vectors, events, handoffs, works, documents with fragments and usage. Synthetic, with a fixed random seed.
- A script that runs the read operations of SPRINT-155 there, takes the SELECTs they really send with their parameters, and runs `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)` on each **with the same role and network setting**. A plan taken as the owner is not valid.
- A report per query: time, buffers, rows read against rows returned, index used and full scans of large tables; the slowest first. Also which operators in use are leakproof, from `pg_proc`.
- One command that starts a container of its own from `pgvector/pgvector:pg17` (a name of its own, no named volume, a free port only on `127.0.0.1`), fills it, measures, writes the report and, at the end or on any failure, removes that container and its data.
- The limits of the container, in one place: 2 CPUs (`--cpus=2`), 2 GB of memory with no more swap (`--memory=2g --memory-swap=2g`), 512 MB of `shared_buffers`, 256 MB of `maintenance_work_mem`, no parallel workers, 10 connections.
- The Elixir side, which runs outside the container, with `nice -n 15` and 4 schedulers. 15 minutes in all, and it does not start with less than 10 GB of free disk.
- It uses the Docker engine that is already running. If none answers, it says so and ends: the script itself never starts, stops or configures Docker Desktop or OrbStack.
- The first report summed up in `docs/PERFORMANCE.md`, with the answer about `lexical_index` and `jsonb @>`.

### Fuera

- Adding indexes or changing queries: SPRINT-157.
- Running it in CI: no workflow and no label.
- The service `db` of `docker-compose.yml`, its container and its volume: they are not used or changed.
- A limit of time by query that makes a test fail: it depends on the machine.
- Real data of any network.

## Plan de implementación

Tests first in each step.

1. The seed, with a small size that a test can run.
2. The capture and the EXPLAIN, with a test that the role is `tejente_app`.
3. The command with its limits and cleaning; the report; one full run.
4. Write the results.

## Decisiones ya tomadas

- Ricardo, 2026-12-29: the improvements are split into sprints and the measurement goes first; the others depend on it.
- Ricardo, 2026-12-29: the measure does not depend on CI and runs in Docker with limits. A Postgres without Docker was offered and he chose Docker, which gives a real limit of CPU and memory.
- Settled while planning, not asked: the figures of the limits, and that the script does not start the engine.
- Settled while planning, not asked: what is compared is the plan, the rows and the buffers; the times of this machine are only a guide, not those of production.
- Settled while planning, not asked: sizes of the large network: 100 000 claims, 500 000 events, 20 000 handoffs, 20 000 works, 5 000 documents and only 10 000 vectors, since building their index is probably the slowest part. So the search by meaning with 100 000 claims is not measured. They are a guess of a large customer, not a figure of production.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The script refuses a database whose name does not end in `_bench` — test.
- [ ] The queries are explained as `tejente_app` with the network set — test that reads the role in the captured session.
- [ ] The seed with a small size and the report run in the normal suite in less than 10 s — duration of the test.
- [ ] A full run ends within 15 minutes with the limits above — its output, with duration, highest memory and disk used, written in `docs/PERFORMANCE.md`. If it does not fit, the network is made smaller, not the limit larger.
- [ ] The container runs with the limits of CPU and memory above — `docker inspect` in the output of the run.
- [ ] After a run that ends well, one that fails and one interrupted, neither its container nor its data is left, and the other containers and the Postgres on port 5436 go on — the three runs with the small size, done locally and written in the pull request.
- [ ] With no Docker engine running, the command ends with a clear message and starts nothing — test with a false address of the engine.
- [ ] `docs/PERFORMANCE.md` says, with its plan, whether the search by words uses its GIN index under row level security, and whether `jsonb @>` can use one — the report of that run.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No paid AI call.

## Riesgos y límites

- What could break: nothing of the product. The machine may get slow during the run: one at a time, and never together with the full suite.
- What must not be touched: row level security, production data and any container or Postgres that the script did not start: it removes only the container whose id it was given, and never uses `prune`.
- The full run needs a Docker engine running. If it is off, the executor may start it (Ricardo, 2026-12-29: Docker is to be used sensibly), says so in the pull request, and does not stop it afterwards, since other sessions may be using it.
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
- Start: 2026-12-29T17:19:42+01:00
- Branch: perf/sql-reads

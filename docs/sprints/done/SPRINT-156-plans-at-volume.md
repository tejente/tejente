---
id: SPRINT-156
title: See the query plans with a large network
slug: plans-at-volume
status: done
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

- [x] The script refuses a database whose name does not end in `_bench` — test. **Evidence:** PF9 tests (the module and the SQL guard) and `bench_queries.sh --database tejente_dev`, refused.
- [x] The queries are explained as `tejente_app` with the network set — test that reads the role in the captured session. **Evidence:** PF9 PF10 test: role and network read from the session that sent each query. In the full report 78 queries run as `tejente_app` and 8, none on `knowledge.*`, as `postgres`.
- [x] The seed with a small size and the report run in the normal suite in less than 10 s — duration of the test. **Evidence:** 5.2 s in the review; the whole file of tests 11.9 s with the later tests of the script.
- [x] A full run ends within 15 minutes with the limits above — its output, with duration, highest memory and disk used, written in `docs/PERFORMANCE.md`. If it does not fit, the network is made smaller, not the limit larger. **Evidence:** 266 s of 900; container 734 MiB of 2 GB; 2.4 GB of data. In `docs/PERFORMANCE.md`.
- [x] The container runs with the limits of CPU and memory above — `docker inspect` in the output of the run. **Evidence:** `NanoCpus=2000000000 Memory=2147483648 MemorySwap=2147483648`, port on 127.0.0.1 only.
- [x] After a run that ends well, one that fails and one interrupted, neither its container nor its data is left, and the other containers and the Postgres on port 5436 go on — the three runs with the small size, done locally and written in the pull request. **Evidence:** small size: good (0), failing (1), INT (130) and TERM (143); containers and volumes as before and 5436 answers. A signal while the container is being created is tested with a fake `docker`.
- [x] With no Docker engine running, the command ends with a clear message and starts nothing — test with a false address of the engine. **Evidence:** PF11 test with `DOCKER_HOST=tcp://127.0.0.1:1`: `no Docker engine answers`, `nothing was started`.
- [x] `docs/PERFORMANCE.md` says, with its plan, whether the search by words uses its GIN index under row level security, and whether `jsonb @>` can use one — the report of that run. **Evidence:** section "Row level security and the indexes": neither can enter a GIN as `tejente_app`, also with the sequential scan off.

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

- Worktree: `../tejente-sql-reads`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-155 to SPRINT-164, from the branch `perf/sql-reads`
- CI: not run
- Review: sprint-reviewer: one blocker (a signal during `docker create` left the container), fixed in round 1 of 2 with six minor points; the orchestrator read the fixes and they were not reviewed again
- Merge (commit): none
- Notes / blockers: OrbStack was off: the executor started it, as this file allows, and it stays on. `mix test --stale`: 0 failures, before the fixes; after them, only the tests of the measurement. Not run: S3, CI. Found: `review_queue` fails with 2 000 proposals waiting and `explore answerable` / `for_me` do not end in 60 s on the large network (SPRINT-161). If `docker create` takes more than 30 s after a signal, its container could stay, with the label `tejente.bench=1`
- Start: 2026-12-29T17:19:42+01:00
- Branch: perf/sql-reads
- End: 2026-12-29T18:44:05+01:00

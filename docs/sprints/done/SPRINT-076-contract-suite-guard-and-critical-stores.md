---
id: SPRINT-076
title: "Contract suite: guard, split and critical stores"
slug: contract-suite-guard-and-critical-stores
status: done
priority: 50
created_at: 2026-12-21
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, tests]
---

# SPRINT-076 — Contract suite: guard, split and critical stores

## Objetivo

A developer of `knowledge` learns from CI when a port method has no contract, and the doubles of the most used stores and of access control behave as the Ecto adapters.

## Contexto

- Case `case_f28a4564-33ac-4d37-b3b0-3c73e7b589e2`, planning work `work_93c6e4c9-7fa1-4b6d-aad6-9d56e4017d2e` (agreed design).
- Code read at `dev` 5e447b7. Read what earlier sprints merged before touching shared files.
- The contract suite already exists (ADR-020): `apps/tejente_knowledge/test/support/contracts.ex`, run by
  `test/tejente/knowledge/contract_test.exs` (in memory) and `test/tejente/knowledge/postgres/contract_test.exs`
  (Ecto). This work completes it; it does not add a second one.
- Past divergence of a double: ADR-047 (`AccessControl`).

## Alcance

### Dentro

- Split `contracts.ex` into one file per port (or small group) under `test/support/contracts/`, same test names.
- Guard test: takes the ports of `Stores.postgres()` (their `@behaviour`), plus `AccessControl` and
  `AreaRegistry`, reads their callbacks with `behaviour_info(:callbacks)`, and fails when one is neither called
  by the suite nor in an exempt list with a reason. It also fails on an exempt entry that is already covered or
  no longer exists.
- Contracts for trays (`pending`), work (all callbacks), handoffs, access requests, documents, `AccessControl`
  and `AreaRegistry` (in-memory double against `ConfigAccessControl` and `ConfigAreaRegistry`, same network
  configuration).
- Exempt for good: `clock`, `closing`, `destinations` (not data stores), each with its reason. Exempt as pending:
  what SPRINT-077 and SPRINT-078 cover, naming the sprint.

### Fuera

- `networks` and `accounts` fakes; doubles of external services (LLM, embedder, judge, notifier, vault, fetcher,
  document reader).
- Rewriting or moving the existing Ecto-only store tests.
- Changes of domain behaviour.

## Plan de implementación

1. Split the suite with no change of tests; green.
2. Spec first: the next free R-id for contract coverage in `docs/SPEC.md`; a short note under the next free ADR.
3. Guard test, see it fail, then fill the exempt list.
4. One store at a time: contract, red on either adapter, fix, green, commit.
5. `AccessControl` and `AreaRegistry`: cover roles, owner, delegations, context and claim visibility,
   `discoverable` areas and the network administrator.

## Decisiones ya tomadas

User, 2026-12-21:
- Only `knowledge`. All its incomplete data ports, plus `AccessControl` and `AreaRegistry`.
- A guard test keeps the suite complete.
- On a divergence Ecto is the reference and the in-memory double is fixed. If Ecto clearly contradicts
  `docs/SPEC.md` or an ADR, fix Ecto in this sprint. If it needs a change of domain behaviour and the right one
  is not clear, block the sprint and ask.

Settled while planning (the user may correct them):
- Three sprints (the second of the two agreed was too large).
- A contract asserts what the port's documentation promises: results, filters, order where documented,
  replace on save, rollback, and isolation between networks. Row locks stay in the PostgreSQL-only tests.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The split suite runs the same tests as before plus the new ones, on both adapter sets — test count and names in the PR.
- [ ] The guard fails when a callback is removed from the suite, and on a stale exempt entry — test of the check itself.
- [ ] Trays, work, handoffs, access requests, documents, `AccessControl` and `AreaRegistry` have no exempt callback — guard test.
- [ ] Every divergence found is listed in the PR with its fix, or with the reason it stays and a comment where the double differs — PR body.
- [ ] No test of the existing suite is removed or weakened — diff review.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

Report in the PR how long the two contract test files take before and after.

## Riesgos y límites

- Real divergences will appear; fixing them is part of the sprint.
- The PostgreSQL run is not async: it makes CI slower.
- What must not be touched under any circumstances: real networks and production; applied migrations.
- Migrations, schema or public API changes: none expected; a fix that needs one is expand only.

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
- Start: 2026-12-21T21:20:48+01:00
- Branch: sprint/sprint-076-contract-suite-guard-and-critical-stores

## Executor notes (SPRINT-076)

Doubts decided by the executor (narrowest, reversible option):

- **`clock` is not exempt.** The sprint listed `clock` as exempt for good, but the suite already calls it
  (`a.d.clock.now`), and the guard fails on an exempt entry that is covered. Only `closing` and `destinations`
  stay exempt for good (CT4 says so).
- **R-id prefix `CT`** (`CC` was taken by concurrency); ADR-095.
- **One open access request per person and area** is a unique index of the table; the double does not enforce it
  because `AccessListTest` (PG1/PG2) builds 101 open requests of one person. Not changing an existing test: the
  refusal is checked in the Ecto contract file only, with a comment in the double.
- **`AccessControl` double** now computes what `ConfigAccessControl` computes (same `EffectiveLevel` over a
  `NetworkConfig` made from the world, with the world's clock) instead of its own simplified rules.
- **`Postgres.empty!`** did not empty `documents`: added to its table list (test support only).
- PR: https://github.com/tejente/tejente/pull/24
- End: 2026-12-21T21:43:24+01:00

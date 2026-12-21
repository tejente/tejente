---
id: SPRINT-078
title: "Contract suite: entities and the remaining ports"
slug: contract-suite-entities-and-remaining
status: done
priority: 50
created_at: 2026-12-21
depends_on: [SPRINT-077]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, tests]
---

# SPRINT-078 — Contract suite: entities and the remaining ports

## Objetivo

Every data port of `knowledge` is checked on both adapter sets, with no pending exemption.

## Contexto

- Case `case_f28a4564-33ac-4d37-b3b0-3c73e7b589e2`, planning work `work_93c6e4c9-7fa1-4b6d-aad6-9d56e4017d2e` (agreed design).
- Code read at `dev` 5e447b7. Read what earlier sprints merged before touching shared files.
- The contract suite already exists (ADR-020): `apps/tejente_knowledge/test/support/contracts.ex`, run by
  `test/tejente/knowledge/contract_test.exs` (in memory) and `test/tejente/knowledge/postgres/contract_test.exs`
  (Ecto). This work completes it; it does not add a second one.
- Past divergence of a double: ADR-047 (`AccessControl`).

## Alcance

### Dentro

- Contracts for the entity store, entity purge, answer verdicts, AI usage, network status and network data.
- The callbacks still missing of events, subscriptions, vector index, lexical index and usage log.
- Leave no pending entry in the guard's exempt list.
- A method that only PostgreSQL can honour may stay exempt for good, with its reason and the test that covers it.

### Fuera

- `networks` and `accounts` fakes; doubles of external services (LLM, embedder, judge, notifier, vault, fetcher,
  document reader).
- Rewriting or moving the existing Ecto-only store tests.
- Changes of domain behaviour.

## Plan de implementación

1. One port at a time: contract, red on either adapter, fix, green, commit.
2. Where a PostgreSQL-only test already covers a callback, move the case into the suite only if the double
   implements it; keep the original test.
3. Check the guard has no pending entry; update `docs/SPEC.md`.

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

- [ ] The exempt list has no pending entry, and each permanent one states its reason and its covering test or why none is needed — guard test and review.
- [ ] The new contracts pass on both adapter sets.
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
- Start: 2026-12-21T23:14:23+01:00
- Branch: sprint/sprint-078-contract-suite-entities-and-remaining

## Executor notes

- The new tests carry CT6, added to `docs/SPEC.md`. No pending exempt entry is left (`Exempt.pending() == []`, a
  guard test); the two permanent ones are `closing` and `destinations`, as before.
- Subscriptions had every callback called and asserted; what nothing asserted was the order of `for_claim`,
  `for_area` and `near_queries`, replace on save, rollback and isolation. `subscription_store.ex` adds them.
- No rollback case for `ai_usage`, `network_status` and `usage.activity`: those ports take a scope and are
  written outside transactions.
- One fix in an Ecto adapter (EN21): `EctoEntityPurge` compared names folded by `Entity.fold/1` with texts
  folded by `knowledge.tejente_words`, which also turns `ø`, `ß` or `ł` into plain letters, so the predicted
  gaps and the uses naming an entity called with them survived its deletion. Both sides now go through
  `tejente_words`. The contract was red on Ecto before the fix.
  Review round 1: `tejente_words` can also shorten a name or leave nothing of it (`km²` to `km`, `siʻ` to `si`,
  `ʼʼʼ` to nothing), which deleted unrelated uses and gaps, so the three-letter limit is applied again to the
  folded name, from `@min_name`. The contract also keeps a name from matching inside another word.
- `EventStore.recent`: the port said both "the filter is the one of `read`" and "(`types`, `from`)". The adapter
  applies only `types` and `from`; the double and the port documentation now say the same. The only caller
  passes no other key of `read`.
- Divergences fixed in the double:
  - `entities.save` accepted a repeated external identifier in an area and type (`entities_external_id`);
    `find_by_external_id` with `nil` found an entity without identifier.
  - `subscriptions.find_same` told a missing tag from a nil one.
  - `verdicts.save` kept whole numbers as integers.
  - `ai_usage.record` crashed with no scope, kept more than ten decimals and took any kind, cost source or status.
  - `network_status` crashed for a network the world does not hold and took any status.
  - `events.append` took a repeated id; `recent` filtered by stream, area and until; `agent_made` kept an event
    marked `human: false`. The same mark in `usage.activity`.
  - `vectors.indexed` repeated a repeated id; `vectors.nearest` and `lexical.search` broke ties by id and not by
    first save.
  - `lexical.alias_questions` answered in insertion order, the table by row id.
  - `network_data.purge` left the verdicts, the AI usage and the trays.
  - `purge.purge` counted neither gaps nor works, ignored the excerpt of an example, removed any subscription
    that mentioned a claim anywhere and did not restore usage, questions and verdicts after a failed transaction.
- Divergences that stay, each with a comment in the double:
  - Positions (`events`, `usage.activity`) are per network in memory and one sequence of the instance in the
    table; only their order is promised.
  - Order by id is byte order in memory and the database collation in the table (`alias_questions`,
    `active_networks`); the test database uses `C.UTF-8`.
  - A usage or AI usage record made inside a failed transaction stays in memory; callers record outside them.
  - A call of no network is dropped by the double: only the instance report reads it, and it is not a callback.
  - The double accepts an AI call with no status or cost source, which the columns refuse: `ListActivityTest`
    seeds calls that way.
  - The networks of a test world count as recorded from the start; the table lists only those with a row.
  - `vectors.nearest` compares every row exactly (no approximate index, no overfetch) and takes a vector of any
    size; `nearest` and `near_queries` use the dot product, the cosine for unit vectors.
  - Word folding in memory keeps `ø`, `ß` or `ł` (`lexical.search`, `purge`).
  - The purge of the double applies the name limit to the `Entity.fold/1` form only, so a name the table
    shortens (`km²`) still matches, in memory only, a text written the same way.
- PR: https://github.com/tejente/tejente/pull/27
- End: 2026-12-22T00:08:00+01:00

---
id: SPRINT-077
title: "Contract suite: skills, pointers, workflows, cases and fragments"
slug: contract-suite-skills-pointers-workflows
status: done
priority: 50
created_at: 2026-12-21
depends_on: [SPRINT-076]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, tests]
---

# SPRINT-077 — Contract suite: skills, pointers, workflows, cases and fragments

## Objetivo

The in-memory skill, pointer, workflow, case and fragment stores behave as their Ecto adapters, checked by the shared suite.

## Contexto

- Case `case_f28a4564-33ac-4d37-b3b0-3c73e7b589e2`, planning work `work_93c6e4c9-7fa1-4b6d-aad6-9d56e4017d2e` (agreed design).
- Code read at `dev` 5e447b7. Read what earlier sprints merged before touching shared files.
- The contract suite already exists (ADR-020): `apps/tejente_knowledge/test/support/contracts.ex`, run by
  `test/tejente/knowledge/contract_test.exs` (in memory) and `test/tejente/knowledge/postgres/contract_test.exs`
  (Ecto). This work completes it; it does not add a second one.
- Past divergence of a double: ADR-047 (`AccessControl`).

## Alcance

### Dentro

- Contracts for every callback of the skill, pointer, workflow, case and fragment stores, on both adapter sets.
- Remove their pending entries from the guard's exempt list.

### Fuera

- `networks` and `accounts` fakes; doubles of external services (LLM, embedder, judge, notifier, vault, fetcher,
  document reader).
- Rewriting or moving the existing Ecto-only store tests.
- Changes of domain behaviour.

## Plan de implementación

1. One store at a time: contract, red on either adapter, fix, green, commit.
2. Remove its exempt entries in the same commit.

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

- [ ] Skills, pointers, workflows, cases and fragments have no exempt callback — guard test.
- [ ] Their contracts pass on both adapter sets — `contract_test.exs` and `postgres/contract_test.exs`.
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
- Start: 2026-12-21T22:00:14+01:00
- Branch: sprint/sprint-077-contract-suite-skills-pointers-workflows

## Executor notes

- The new tests carry CT5, added to `docs/SPEC.md` (CT2 names the SPRINT-076 ports only).
- "Refused" is asserted as any raise plus a discarded transaction (`Helpers.assert_refused/3`): the tables raise a
  `Postgrex.Error`, the doubles a `RuntimeError`. The second system skill stays a `DomainError` on both sides.
- Divergences, all fixed in the double (the Ecto adapters and `lib/` are unchanged):
  - `skills.save` accepted a second skill with the same name in one area (`skills_area_name`).
  - `skills.save_install` accepted a second record of one agent for one skill (`skill_installs_agent`).
  - `workflows.save` accepted a second proposed or active workflow in one area (`workflows_one_per_area`).
  - `workflows.save_version` accepted a second pending version of a workflow (`workflow_versions_one_pending`)
    and a repeated version number (`workflow_versions_number`).
  - `fragments.get_many` answered in the order asked, repeating a repeated id; the table answers each fragment
    once, by document, version and position.
  - `fragments.claims_of` listed the claims in link order; the table lists them by claim id.
- Left as it is, with a comment in the double: `fragments.save_all` accepts a fragment with no `vector_id`, which
  the column refuses. `Fragment.build` always sets one.
- Left as they are, with a comment in the double:
  - The Ecto upserts leave some filter columns unchanged while the doubles replace the whole record:
    `skills.kind`; `skill_id` of skill versions; `skill_id`, `actor` and `key_id` of installs; `area` and `workflow_id` of cases;
    `workflow_id`, `number` and `area` of workflow versions; `pointer_id` of pointer revisions; `document_id`,
    `version` and `position` of fragments. It stays because the domain never changes those fields of a stored
    record, so no use case can tell the two apart; asserting it would pin what no port documents.
  - Order by id is byte order in memory and the database collation in Postgres (`fragments.get_many`,
    `claims_of`, `by_vector_ids`). It stays because generated ids share a prefix and are lower case, where
    both orders agree; the test database uses `C.UTF-8`.
- Ordering tests insert ids whose sort order differs from the expected one, so ordering by id fails them.
  A refusal is asserted with the name of the unique index, which the double puts in its message.
- Pointers and cases showed no divergence to fix.
- PR: https://github.com/tejente/tejente/pull/25
- End: 2026-12-21T22:46:07+01:00

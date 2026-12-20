---
id: SPRINT-067
title: "Network skill 3/4: skill setup and setup-update"
slug: skill-setup-and-setup-update
status: done
priority: 68
created_at: 2026-12-20
depends_on: [SPRINT-066]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [skill, system-skill, mcp]
---

# SPRINT-067 — Network skill 3/4: skill setup and setup-update

## Objetivo

Any agent installs the network skill with `skill setup` knowing nothing else, and an admin's agent edits the house rules with `skill setup-update`.

## Contexto

- Work `work_7ff6d460-a429-4069-a471-c0bfaf3d6669` (network `muse`), definition revised 2026-12-20.
- Claim `claim_3ba2a7f8-df1c-4683-87ce-5e84209ac1e9`: mission of the skill.
- Custody `document_f1ef3b30-9e76-4031-83cc-16945f6126a1`: core template draft (English). Copy it into the repo; do not rewrite it from memory.
- Custody `document_ae29b486-2813-4387-abe8-4bd433c74dd5`: notes on the draft.
- Permission precedent for admin only: `knowledge.entity.trust` (`shared/application/permissions.ex`, `api_key_profiles.ex`).

## Alcance

### Dentro

- `skill setup`: no arguments needed; returns the latest approved version with its sha256, the name, how to verify and `report` it, and a suggested line for `CLAUDE.md` / `AGENTS.md`.
- `skill setup-update` (`requestId`, `houseRules`, `confirm: true`): a new approved version with the same core.
- New permission `knowledge.skill.govern`, admin only, for `setup-update`.
- `skill setup` with `declined: true` records that this agent's person said no.
- Schema, `help`, tool description, router and no-leak world.

### Fuera

- Editing the core through the MCP.
- A second approval for house rules.
- `whoami` and `pending` (SPRINT-068).
- A web editor.

## Plan de implementación

1. Spec first: SS12 to SS18.
2. Use cases `Setup` and `SetupUpdate` with in-memory tests.
3. Permission, profiles of keys and the `skill` tool.

## Decisiones ya tomadas

- `setup-update` changes only the house rules, publishes directly with confirmation, history and way back by `retire` (Ricardo approved two layers, 2026-12-20; direct publication as written in the work).
- `setup` writes nothing but the delivery and the refusal: Tejente installs nothing.
- The suggested `CLAUDE.md` line is only text: the agent writes it with the person's yes.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] An agent key that sees no area gets the package from `setup` and reports 1.0.0 — test `SS12`.
- [ ] `setup-update` as admin creates the next patch version with the core unchanged — test `SS13`.
- [ ] A non-admin, or a key without the permission, is refused and nothing is written — test `SS14`.
- [ ] Without `confirm: true`, with forbidden data or a secret in the rules, it is refused — test `SS15`.
- [ ] A repeated `requestId` creates one version; retiring it offers the previous one — test `SS16`.
- [ ] With the skill archived, `setup` does not offer it — test `SS17`.
- [ ] `declined: true` is recorded for that agent key only and returns no package — test `SS18`.

## Verificación

```bash
cd tejente && scripts/verify.sh
```

Manual: on a simulation network, `skill setup`, verify the hash, `report`, then `setup-update`.

## Riesgos y límites

- The most sensitive channel of the product: it sends instructions to every agent. Admin only, audited.
- Migration for the refusal record: expand only.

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
- Start: 2026-12-20T11:42:27+01:00
- Branch: sprint/sprint-067-skill-setup-and-setup-update
- Worktree: ../tejente-SPRINT-067
- Executor agent: sprint-executor (SPRINT-067)
- Changes: SS12–SS18 and ADR-085; use cases `Setup` and `SetupUpdate`, `HouseRules`, table `knowledge.skill_refusals` (expand only); permission `knowledge.skill.govern`; `skill setup` / `setup-update` in the MCP tool, schema, help, router and no-leak world. Fixed: a run of `#` cut the frontmatter description.
- Verification: `TEST_DB_SUFFIX=_s067 scripts/verify.sh` -> `verify: all green (274s)` (web 519 + 951, knowledge 1596, networks 175, accounts 185, event_bus 38, shared 23, contracts 2; `mix ddd.check_migrations` no issues).
- Manual check: simulation network in the local `_s067` database over HTTP MCP: `setup` (hash matches), `report` installed 1.0.0, `setup-update` 1.0.1, `setup` delivers the new rules.
- Notes: Forbidden data of every area applies to the house rules. `setup-update` refuses when the offered core is not the release's.
- Fix round 1: in a real deployment only the global role `admin` held `knowledge.skill.govern`, so a network admin could not run `setup-update` over MCP. Orchestrator decision (ADR-085): a network admin may add it to a custom key of its network, at creation and on edit; not in `read`, `write` or `full` for people without a role holding it, not implicit; the use case still checks the membership flag, so a demoted admin's key stops working. `knowledge.entity.trust` and OAuth do not change. House rules now refuse invisible characters (SS15).
- Verification of fix round 1: `TEST_DB_SUFFIX=_s067 scripts/verify.sh` -> `verify: all green (269s)`. An earlier run had two failures in `LoginThrottleTest` (`email_taken`, a random e-mail collision in test data this sprint does not touch); the same seed and the next full run passed.
- PR: https://github.com/tejente/tejente/pull/9
- End: 2026-12-20T12:22:12+01:00

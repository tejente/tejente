---
id: SPRINT-065
title: "Network skill 1/4: a skill with no area, governed by admins"
slug: network-skill-without-area
status: done
priority: 70
created_at: 2026-12-20
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [skill, system-skill, mcp]
---

# SPRINT-065 — Network skill 1/4: a skill with no area, governed by admins

## Objetivo

The skill library can hold one skill that belongs to the network and to no area: every member sees it and only admins govern it.

## Contexto

- Work `work_7ff6d460-a429-4069-a471-c0bfaf3d6669` (network `muse`), definition revised 2026-12-20.
- Claim `claim_3ba2a7f8-df1c-4683-87ce-5e84209ac1e9`: mission of the skill.
- Custody `document_f1ef3b30-9e76-4031-83cc-16945f6126a1`: core template draft (English). Copy it into the repo; do not rewrite it from memory.
- Custody `document_ae29b486-2813-4387-abe8-4bd433c74dd5`: notes on the draft.
- Today every skill lives in an area (ADR-058): `skills.area` is `null: false`, the owner is the area's, and the package is kept in custody under that area.

## Alcance

### Dentro

- A skill of kind `system` with no area, at most one per network, in `apps/tejente_knowledge` (`skills/{domain,application,infrastructure}`).
- Its versions keep their text in the version itself, not in custody (custody needs an area).
- Visible to every member and agent key with `knowledge.skill.read` in `list`, `get`, `install`, `report` and the panel `/n/:network/skills`.
- `retire`, `archive`, `reactivate` and the install counts only for a network admin.
- `publish` cannot create or add a version to it.

### Fuera

- Template, birth with the network and backfill (SPRINT-066).
- `setup` and `setup-update` (SPRINT-067).
- `whoami` and `pending` (SPRINT-068).
- Any other skill without an area.

## Plan de implementación

1. Spec first: SS1 to SS5 in `docs/SPEC.md` and its row in `docs/SPEC_INDEX.md`, the next free ADR (exception to ADR-058), `docs/CONTEXT_MAP.md`, `docs/GLOSSARY.md`.
2. Domain, tests first: kind of the skill, visibility and governance rules.
3. Store: expand-only migration (never edit an applied one) and the in-memory adapter.
4. Use cases and every reader that filters by area (list, get, install, report, panel, archive, retire, follow).
5. Edge and web panel; `calls/1` of `test/support/no_leak_world.ex` if an area of data changes.

## Decisiones ya tomadas

- The skill is of the network, without area; all members see it, only admins govern it (Ricardo, 2026-12-20).
- Text stored in the version, to avoid an area-less custody document (technical choice of this plan).
- If a reserved value is used for the area, it must be one no real area id can take (check `AreaTree`).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A member with access to no area lists, gets and installs the skill — test `SS1`.
- [ ] A second system skill in the same network is refused — test `SS2`.
- [ ] A non-admin, area owners included, cannot retire, archive or reactivate it; an admin can — test `SS3`.
- [ ] `skill publish` naming it is refused and writes nothing — test `SS4`.
- [ ] Another network never sees it, and area skills behave as before — test `SS5` and the existing skill tests.

## Verificación

```bash
cd tejente && scripts/verify.sh
```

No manual check: there is no way to create the skill from the MCP until SPRINT-066.

## Riesgos y límites

- Readers that assume `skill.area` is an existing area (owner, notices, `follow`, pending) could crash.
- Schema change: yes, expand only; rolling back the release leaves the new columns unused.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent: sprint-executor (Claude Sonnet 5.5)
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers:
- Start: 2026-12-20T10:24:14+01:00
- Branch: sprint/sprint-065-network-skill-without-area
- Verification: `TEST_DB_SUFFIX=_s065 scripts/verify.sh` -> `verify: all green`. A first run on the default test database failed 5 `accounts` and `networks` integration tests on leftover rows (an interrupted manual `mix test` of the web app); no code changed between the two runs.
- Choices: reserved area `_network` in storage and locks; "network admin" is the membership `admin` flag, now carried in the actors of the network configuration; a system skill is named by `id` or by `name` alone; `publish` refuses its name in any area (`system_skill`).
- Left for later sprints: handoffs cannot be anchored to the system skill and `pending` does not list its delays (SPRINT-068).
- To watch: SPRINT-064 also plans "ADR-083"; this sprint took that number. An area skill that already uses the name `<network>-net` would share it with the system skill (SPRINT-066).
- PR: https://github.com/tejente/tejente/pull/7
- End: 2026-12-20T11:03:02+01:00

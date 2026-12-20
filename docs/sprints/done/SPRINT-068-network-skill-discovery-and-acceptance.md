---
id: SPRINT-068
title: "Network skill 4/4: whoami, pending and full acceptance"
slug: network-skill-discovery-and-acceptance
status: done
priority: 67
created_at: 2026-12-20
depends_on: [SPRINT-067]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [skill, system-skill, mcp]
---

# SPRINT-068 — Network skill 4/4: whoami, pending and full acceptance

## Objetivo

An agent learns from `whoami` that the network skill is missing or old, `pending` shows it as behind, and the whole acceptance of the work passes over MCP.

## Contexto

- Work `work_7ff6d460-a429-4069-a471-c0bfaf3d6669` (network `muse`), definition revised 2026-12-20.
- Claim `claim_3ba2a7f8-df1c-4683-87ce-5e84209ac1e9`: mission of the skill.
- Custody `document_f1ef3b30-9e76-4031-83cc-16945f6126a1`: core template draft (English). Copy it into the repo; do not rewrite it from memory.
- Custody `document_ae29b486-2813-4387-abe8-4bd433c74dd5`: notes on the draft.
- `whoami` is in `apps/tejente_web/lib/tejente_web/mcp/tools.ex`; skill delays come from `pending/application/sources/skill_update.ex`.

## Alcance

### Dentro

- `whoami` returns the state of the network skill for this agent key: name, latest version, version carried, and, when missing or old, the instruction to ask the person before `skill setup`.
- After a refusal it says nothing, until a core marked `important` newer than the refusal.
- `pending` lists the delay of the network skill; approving a new version sends no handoff.
- Fix `types: ["skill_update"]` in `mcp/tool_kit.ex`, if SPRINT-064 or another change has not.
- One acceptance test over MCP on simulation networks with the criterion of the work.

### Fuera

- Waking agents or sending handoffs to the whole network.
- The autonomous loop skill.

## Plan de implementación

1. Spec first: SS19 to SS23.
2. `whoami` and its help entry.
3. Pending source and the handoff exception.
4. Acceptance test; update `docs/`.

## Decisiones ya tomadas

- After a no, offer again only for an important core; house rules never reopen it (Ricardo, 2026-12-20).
- No handoff to the whole network: `pending` tells (work definition).
- `whoami` suggests, never orders: installing always needs the person's yes.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `whoami` of an agent without the skill carries the instruction; after `report` it does not — test `SS19`.
- [ ] After `declined`, it stays silent through house rule versions and speaks again with an important core — test `SS20`.
- [ ] An agent on v1 sees the delay in `pending` after `setup-update`, with no handoff sent — test `SS21`.
- [ ] `pending` accepts `types: ["skill_update"]` — test `SS22`.
- [ ] The acceptance of the work: birth, `setup`, report, `setup-update`, delay, update, core upgrade keeping the rules, non-admin refused, archive — test `SS23`.

## Verificación

```bash
cd tejente && scripts/verify.sh
```

Manual, after deploy and outside this sprint: two real agents on a simulation network.

## Riesgos y límites

- `whoami` is called on every connection: keep the read cheap and never make it fail because of the skill.
- A key that may not read skills gets no mention of it.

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
- Start: 2026-12-20T12:30:16+01:00
- Branch: sprint/sprint-068-network-skill-discovery-and-acceptance
- Worktree: ../tejente-SPRINT-068
- Executor agent: sprint-executor (SPRINT-068)
- Changes: SS19–SS23 and ADR-086; use case `DiscoverSetup` and `networkSkill` in `whoami` (with its help rule); `pending` lists the delay of the network skill, with no area and no handoff; a successful non-trial `report` of the network skill removes this key's refusal (`SkillStore.delete_refusal`, no migration); house rules refuse more invisible characters and C1 controls (SS15). `types: ["skill_update"]` was already accepted by `tool_kit.ex`: only its test (SS22) is new.
- Verification: `TEST_DB_SUFFIX=_s068 scripts/verify.sh` -> `verify: all green (289s)` (web 1005 + 476, knowledge 1607 with 2 excluded, accounts 186, networks 175, event_bus 38, shared 23; `mix ddd.check_migrations` no issues).
- Notes: SS23 simulates the new core by marking the existing versions as made by an older core, since the core is compiled into the release. `pending` keeps listing the delay after a refusal (ADR-086). No core is `important` yet; SS20 injects one.
- PR: https://github.com/tejente/tejente/pull/10
- End: 2026-12-20T12:46:44+01:00

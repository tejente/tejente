---
id: SPRINT-066
title: "Network skill 2/4: core template, birth with the network and upgrades"
slug: network-skill-template-and-birth
status: done
priority: 69
created_at: 2026-12-20
depends_on: [SPRINT-065]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [skill, system-skill, mcp]
---

# SPRINT-066 — Network skill 2/4: core template, birth with the network and upgrades

## Objetivo

Every network, new or existing, has its `<network>-net` skill approved in the library, and a release with a new core publishes a new version by itself.

## Contexto

- Work `work_7ff6d460-a429-4069-a471-c0bfaf3d6669` (network `muse`), definition revised 2026-12-20.
- Claim `claim_3ba2a7f8-df1c-4683-87ce-5e84209ac1e9`: mission of the skill.
- Custody `document_f1ef3b30-9e76-4031-83cc-16945f6126a1`: core template draft (English). Copy it into the repo; do not rewrite it from memory.
- Custody `document_ae29b486-2813-4387-abe8-4bd433c74dd5`: notes on the draft.
- `NetworkCreated` carries `network_id` and `name`; `NetworkStatusSubscriber` shows how knowledge consumes it. The public URL is `TejenteWeb.Mail.public_url/0`, else the endpoint URL.

## Alcance

### Dentro

- The core template in the repo (English), with holes for name, description and URL, and a `{house_rules}` section.
- An idempotent use case `EnsureSystemSkill`: render core plus current house rules and publish an approved version only when the text differs.
- Run it on `NetworkCreated` (idempotent subscriber, `Actor.system()`) and at boot for existing networks.
- A core version number and an `important` flag per core, both in code.

### Fuera

- Editing the house rules (SPRINT-067).
- Notices to agents (SPRINT-068).
- Renaming the skill.

## Plan de implementación

1. Spec first: SS6 to SS11, an ADR for birth and upgrade.
2. Template file plus a byte-for-byte fixture test, like `fixtures/prompts.json`.
3. Use case with in-memory tests.
4. Subscriber wired in `config/config.exs`; boot step in `TejenteWeb.Boot` for existing networks.

## Decisiones ya tomadas

- Name `<network>-net`, fixed at creation: renaming the network only updates the text (Ricardo, 2026-12-20). A network id too long for the 64 character skill name is truncated before `-net`.
- The core is in English and tells the agent to work in the user's language (Ricardo, 2026-12-20).
- A release never overwrites the house rules.
- Version numbers: a new core bumps the minor, anything else the patch.
- A network with no description renders a generic topic line.
- An archived system skill gets no new versions.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Creating a network leaves `<network>-net` 1.0.0 approved and stable — test `SS6`.
- [ ] A redelivered event or a second boot publishes nothing — test `SS7`.
- [ ] A network that existed before gets the skill at boot — test `SS8`.
- [ ] A new core publishes a new version that keeps the house rules byte for byte — test `SS9`.
- [ ] The rendered core matches its fixture and names only tools the router declares — test `SS10`.
- [ ] Renaming the network keeps the skill name; an archived skill gets no version — test `SS11`.

## Verificación

```bash
cd tejente && scripts/verify.sh
```

Manual: on a simulation network (never Laura's), create the network and `skill get` the skill.

## Riesgos y límites

- Two nodes booting at once must publish one version (lock as in `uow.in_area`).
- No external call inside a transaction.
- A failure to render must not stop boot or network creation.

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
- Start: 2026-12-20T11:09:47+01:00
- Branch: sprint/sprint-066-network-skill-template-and-birth
- Executor: template copied from custody and checked against its sha256 `f91ce05f…` (6062 bytes). Spec
  SS6–SS11 and ADR-084 (083 was taken by SPRINT-065). Commits `1308f3b`, `8c20693`, `ebff82f`, `e09702b`.
- Verify (`TEST_DB_SUFFIX=_s066 scripts/verify.sh`): `verify: all green (258s)`.
- Manual (local dev node on a throwaway database `tejente_s066_manual`, dropped afterwards; no production):
  created network `sim-s066`; MCP `skill get` and `install` of `sim-s066-net` returned 1.0.0 approved, with
  sha256 `74cd13a5…` matching the decoded text. Booting again with the skill removed recreated it from the
  boot task, and a further boot kept one version.
- Decision (orchestrator): an area skill holding `<network>-net` is left alone and the system skill is
  `<network>-net-2` (next free number), within 64 characters; fixed once created.
- Deploy: SPRINT-065 must be fully deployed before this release; rolling back past it is unsafe (ADR-084).
- Open: a rename or new description reaches the text at the next boot, not at once (the sprint names only
  creation and boot as triggers); a network resumed from suspension gets the skill at the next boot.
- PR: https://github.com/tejente/tejente/pull/8
- End: 2026-12-20T11:32:52+01:00

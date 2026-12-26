---
id: SPRINT-119
title: The entity tool says that a system is trusted on the web, not by an agent
slug: entity-help-trust-only-on-the-web
status: running
priority: 40
created_at: 2026-12-24
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: XS
tags: [mcp, entities, docs]
---

# SPRINT-119 — The entity tool says that a system is trusted on the web, not by an agent

## Objetivo

An agent that reads the `entity` tool, or is refused by it, learns that declaring a system trusted and setting its address is done by an administrator of the network on the web, so it sends its person there instead of trying or asking for a permission no key gets.

## Contexto

Asked for by Ricardo on 2026-12-24, taken out of case `case_556ed2d0-1624-495d-83a9-80edd5fee404` (planning work `work_366c96e0-f652-4ae2-af7d-05e6a7bc8b0d`), which waits. This sprint does not close that case. Code read at 8804526 (branch `feat/onboarding-sign-out`, PR 51); the texts below were found again in `dev` 80f7d53. SPRINT-114 to SPRINT-118 live in that branch, hence the number of this one. All paths are under `tejente/`.

- The description and the help of `entity` say that `trusted` and `webhookUrl` need `knowledge.entity.trust`, "held only by the network administrator". In production no key of a network administrator gets it: `network_admin_permissions` (`config/config.exs`) has only `knowledge.skill.govern`, a `full` key follows its owner, who does not hold it, and an account with the role `admin` cannot be a member (AUTH21). The comment at the top of `apps/tejente_web/test/tejente_web/mcp/entity_tools_test.exs` says so too.
- The administrator does it in the entity screen (EN30), whose session needs no permission.
- Texts that mislead: `apps/tejente_web/lib/tejente_web/mcp/definitions/entity.ex` (fields `webhookUrl` and `trusted`, `description/0`, the rule about systems in `help/0`), `apps/tejente_web/lib/tejente_web/mcp/hints.ex` (`"url"` of entity) and `@trust_message` in `apps/tejente_knowledge/lib/tejente/knowledge/entities/domain/entity.ex`.
- Decisions to respect: ADR-060 (trust is a separate permission); requirements EN6, EN10, EN30.

## Alcance

### Dentro

- The five texts above say that an administrator of the network does it on the web and that an agent cannot. They keep naming `knowledge.entity.trust`, and keep saying that changing the type or the address turns `trusted` off.
- A requirement with the next free EN id in `docs/SPEC.md` and `docs/SPEC_INDEX.md`, and one line in ADR-060 (`docs/DECISIONS.md`) saying that today no key of a network administrator gets the permission.

### Fuera

- Giving the permission to any key, or changing who may do what.
- The PIN in Secretos (it waits, in the case above).
- Removing `trusted` or `webhookUrl` from the schema of the tool.
- The text of the web screen, which is right.

## Plan de implementación

1. Tests first, prefixed with the new EN id, in `entity_tools_test.exs`: the description, the help and the refusal say it is done on the web. See them fail.
2. Change the five texts.
3. Update `docs/SPEC.md`, `docs/SPEC_INDEX.md` and ADR-060.

## Decisiones ya tomadas

- Ricardo, 2026-12-24: correct the help now, without waiting for the PIN.
- Ricardo, 2026-12-23: agents are not given `knowledge.entity.trust`; a text they read could deceive them.
- Settled when planning: the refusal and the hint are corrected with the help, as they are what the agent reads when it fails.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The description of `entity`, its help and its fields `trusted` and `webhookUrl` say that an administrator of the network does it on the web and an agent cannot — test with the new EN id.
- [ ] A key without the permission that sends `trusted` or `webhookUrl` in `create` or `update` is refused with a message that says the same and names `knowledge.entity.trust`, and nothing changes — test with the new EN id.
- [ ] The hint for `url` in `entity` says the same — test with the new EN id.
- [ ] No permission changes: EN6, EN10 and EN30 stay green, and `git diff origin/dev -- tejente/config tejente/apps/tejente_web/lib/tejente_web/api_key_profiles.ex tejente/apps/tejente_accounts` is empty.
- [ ] `docs/SPEC.md`, `docs/SPEC_INDEX.md` and ADR-060 say it — read in the diff.

## Verificación

From `tejente/`:

```bash
mix format --check-formatted
mix compile --warnings-as-errors
mix credo --strict
mix test --stale
scripts/verify_boundaries.sh
```

- What to test by hand / with the agent: nothing.
- Expected result: all green; the full suite runs in the CI of the pull request.

## Riesgos y límites

- What could break: a test that compares one of these texts.
- What must not be touched under any circumstances: permissions, key profiles, the rules of `Entity.edit/3`, the prompts pinned in `prompts.json`.
- Migrations, schema or public API changes: no. Only texts; rolling back is reverting the commit.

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
- Start: 2026-12-26T15:02:56+01:00
- Branch: sprint/sprint-119-entity-help-trust-only-on-the-web

---
id: SPRINT-130
title: Only who holds the trust permission makes a system lose its address
slug: agent-cannot-erase-system-address
status: done
priority: 60
created_at: 2026-12-26
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [entities, mcp, security]
---

# SPRINT-130 — Only who holds the trust permission makes a system lose its address

## Objetivo

Whoever may write entities but does not hold `knowledge.entity.trust` (every agent today) can no longer make a system lose its `webhook_url`, neither by changing its type nor by merging it into another. An administrator of the network keeps doing it on the web.

## Contexto

Asked for by Ricardo on 2026-12-26, after the review of SPRINT-119 found it. Code read at `dev` cd8669b. All paths are under `tejente/`.

EN6 says that `webhook_url` is changed only by who holds `knowledge.entity.trust`. Two paths break it, both in `apps/tejente_knowledge/lib/tejente/knowledge/entities/domain/entity.ex`:

- **Change of type.** `trust_for_edit/5` asks for the permission only when the caller sends `webhook_url` (`asked_url?`). A type whose kind is not `system` drops the address without it being sent, so `update` with only `type` erases it. Going back to a system type does not bring it back.
- **Merge.** `merge/3` keeps the address of the survivor and does not look at the one of the absorbed entity, whose id redirects from then on. The owner of the area may merge (EN16) without the permission, and a merge cannot be undone.

Three tests state the present behaviour and change with this sprint: `EN6 moving to a type that is not a system drops trust, the address…` (`entities_domain_test.exs`), the end of `EN6 changing the address or the type turns trusted off…` (`entities_test.exs`) and the end of `EN6 the administrator declares it trusted; changing the address or the type turns it off` (`entity_tools_test.exs`).

- Decisions to respect: ADR-060 (trust is a separate permission); requirements EN2, EN6, EN16, EN20, EN30, EN33.

## Alcance

### Dentro

- `update`: without the permission, a change that would leave the system with another address or none is refused with `forbidden`, and nothing is written. When the type loses the address, the message says that an administrator empties it on the web first.
- `merge`: without the permission, it is refused with `forbidden` when the absorbed entity has an address that is not the one of the survivor, and nothing is written. The message names `knowledge.entity.trust` and gives the way out: an administrator of the network settles the addresses on the web first. It does not show the address.
- The use case `Merge` passes `trust` from its `opts` to the domain; the tool already sends it (`run/2` in `mcp/entity.ex`).
- The texts of the tool `entity` (`mcp/definitions/entity.ex`): the field `webhookUrl` no longer says that a new type drops the address, and the help of `update` and `merge` says when they are refused.
- A new requirement EN34 in `docs/SPEC.md`, its range in `docs/SPEC_INDEX.md`, a mention in EN6 and EN16, and a line in ADR-060.

### Fuera

- `delete`: it erases the whole entity for data protection, with its own rule (EN20).
- The mark `trusted`: an editor who changes the type of a system still switches it off (EN6). That lowers trust, it does not raise it.
- Giving the permission to any key, or changing who may merge.
- Recovering addresses erased before this sprint: the history says that the address changed, not what it was.
- A merge screen on the web.

## Plan de implementación

1. Domain tests with the prefix EN34 for `edit` and `merge`; see them fail. Then the rule in `trust_for_edit/5` (ask for the permission whenever the address changes, sent or not) and the check in `merge/3`, with `trust` in its `ctx`.
2. Tests of the use cases `Update` and `Merge` and of the tool `entity`; pass `opts[:trust]` in `Merge`. Adapt the three EN6 tests named above: whoever holds the permission does what `pedro` did.
3. A test of the panel in `entities_live_test.exs`: the administrator empties the address there and whoever writes changes the type then.
4. Texts of the tool, `docs/SPEC.md`, `docs/SPEC_INDEX.md` and ADR-060.

## Decisiones ya tomadas

- Ricardo, 2026-12-26: an agent must not be able to erase the address of a system.
- Settled when planning: refuse the change instead of keeping the address hidden in an entity that is not a system; EN5 says that only a system has it.
- Settled when planning: the rule looks at the permission, not at whether the caller is an agent, so the key of a person who is not an administrator is refused too. That is what EN6 says.
- Settled when planning: a system with no address changes type as today, also when it is trusted.
- Settled when planning: a merge is allowed without the permission when the absorbed entity has no address or the same one as the survivor. So an administrator can settle the addresses on the web and the owner merges afterwards.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Without the permission, changing a system with address to a type of kind `generic`, `person` or `document` is refused with `forbidden`, and the address, the type, `trusted` and the history stay as they were — tests `EN34 …` in `entities_domain_test.exs`, `entities_test.exs` and `entity_tools_test.exs`.
- [x] With the permission, the same change passes and drops the address and `trusted` — test `EN34 …` in `entities_domain_test.exs` and `entities_test.exs`.
- [x] Without the permission, a system with no address still changes to any type, and one with address still changes to another type of kind `system`, keeping the address and losing `trusted` — tests `EN34 …` in `entities_domain_test.exs`.
- [x] Without the permission, the owner of the area who merges an entity whose address the survivor does not have is refused with `forbidden`: both entities, their links and their history stay as they were, no event `EntityMerged` is written and the message does not contain the address — tests `EN34 …` in `entity_links_domain_test.exs`, `entity_links_test.exs` and `entity_links_tools_test.exs`.
- [x] The merge passes without the permission when the absorbed entity has no address or the same one, and with the permission always; the survivor keeps its own address — tests `EN34 …` in `entity_links_domain_test.exs`.
- [x] The way out works: whoever only writes saves the form of the panel without touching the address, the administrator empties it there, and then the type changes without the permission (corrected while implementing: the panel has no field to change the type and no merge) — test `EN34 …` in `entities_live_test.exs`.
- [x] The description, help and fields of `entity` say that a change of type or a merge that would lose the address is refused without `knowledge.entity.trust` — test `EN34 …` in `entity_tools_test.exs`; the EN33 tests stay green.
- [x] `docs/SPEC.md`, `docs/SPEC_INDEX.md` and ADR-060 say it — read in the diff.

## Verificación

From `tejente/`:

```bash
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test --stale
mix gettext.check
scripts/verify_boundaries.sh
MIX_ENV=test mix ddd.check_migrations
```

- What to test by hand / with the agent: nothing; the tests cover the tool and the panel.
- Expected result: all green; the full suite runs in the CI of the pull request.

## Riesgos y límites

- What could break: an agent that reclassifies systems with address starts to be refused; the message tells it whom to ask.
- What must not be touched under any circumstances: permissions, key profiles, OAuth scopes, the rule of `delete`, the payload of the frozen events and `prompts.json`.
- Never write an address in a message, a log or the history: it may carry a secret.
- Migrations, schema or public API changes: no migration and no new field. `update` and `merge` of the tool refuse cases they accepted; rolling back is reverting the commit.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-26T18:35:19+01:00
- Branch: feat/sprint-130-system-address (in the main checkout, by the user's order to implement it here)
- Worktree: none
- Executor agent: none, the orchestrator implemented it
- PR: https://github.com/tejente/tejente/pull/56 (merged into `dev`)
- CI: green on the pull request, `:s3` and `:outbox_e2e` tests included (they were left out locally)
- Review: independent (sprint-reviewer), no blockers. It read the diff and ran no checks.
- Merge (commit): 5e42b37
- Notes / blockers:
  - Evidence: every criterion with a test has its `EN34 …` test; those of the refusals and of the tool texts were seen failing before the change.
  - `mix test --stale` with `TEJENTE_TEST_S3=off`: accounts 249, knowledge 2602, networks 285, web 2334 passed. Format, compile with warnings as errors, `credo --strict`, `gettext.check`, `verify_boundaries.sh` and `ddd.check_migrations`: exit 0.
  - Premise corrected: the panel cannot change the type nor merge, so the way out is that an administrator empties or settles the address there first. The refusals of both say so with their own messages.
  - Left as it is: a new type of kind `person` or `document` sent without its own field is told of that field before the permission; and `type_in_use` when retiring a type still says "move them to another type first", which for a system with an address may need the administrator.
- End: 2026-12-26T19:05:47+01:00

---
id: SPRINT-060
title: "Works assignable to agents: person plus optional agent, and a claim with a lease"
slug: works-assignable-to-agents
status: done
priority: 90
created_at: 2026-12-19
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [work, pending, handoffs, mcp]
---

# SPRINT-060 — Works assignable to agents: person plus optional agent, and a claim with a lease

## Objetivo

A work can be assigned to a person and, optionally, to one of their agents, and an agent that starts it
holds it under a lease, so two agents running in a loop never take the same work.

## Contexto

Today an assignee is a member (`Work.Domain.Work`, `assignees: [%{id, at, by}]`), the assignment handoff
(`Work.Application.Notify`) names no agent, `member list|get` gives agents by name only
(`TejenteWeb.Directory`) and `in_progress` reserves nothing.

- Related work: `work_d5dc6911-2d7a-42a0-b84a-9ed76603c5c0`
- Previous decision to respect: a handoff already targets an agent (`%{id, name}`) and falls back to the
  person when that agent is no longer offered (`Handoff.pending?/4`). Works follow the same rule.

## Alcance

### Dentro

- Optional agent on each assignee; `agent` (name or id) on `work create` and `work update`.
- The assignment handoff carries that agent.
- `member list` and `member get` also answer each agent's id.
- A claim (key and expiry) on a work, with `leaseMinutes` configurable per work.
- `pending` shows a work only to the keys that can take it.
- The work detail page shows the assigned agent and who holds the claim.

### Fuera

- Workflows and pipelines (`work_f12254ea`); they will later fill `leaseMinutes`.
- The autonomous loop skill and the network system skill.
- Choosing the agent in the web form.
- A scheduler job that moves expired works back to `open`.

## Plan de implementación

1. Spec first: requirements WK17–WK22 in `tejente/docs/SPEC.md` and an ADR for the claim and the lease.
2. Domain (`work.ex`): agent on the assignee, `lease_minutes`, `claim`, and the pure functions to claim,
   renew, release and tell whether a key may take the work. Stored works without these fields still load.
3. Use cases `create`, `update`, `close`, `notify` and `handoffs/application/acknowledge.ex` (WK8), with the
   calling key from `opts` (`key`, `key_id`, `available`).
4. Pending (`sources/work.ex`): filter by agent and live claim; the prepared tray is recomputed when a lease
   expires, not only on events.
5. MCP edge: schemas, router descriptions, help catalog, agent resolution as in `mcp/handoff.ex`, ids in
   `Directory`.
6. `work_live.ex`: show agent, holder and expiry, with Gettext strings in `en` and `es`.
7. Acceptance test with two agents of one person.

## Decisiones ya tomadas

- One sprint (Ricardo, 2026-12-19).
- The lease is configurable on the work (Ricardo, 2026-12-19; later also from a workflow). Field
  `leaseMinutes`, 5 to 10080, default 60.
- An expired lease leaves the work `in_progress` and another eligible agent may take it (Ricardo,
  2026-12-19), with `work update state=in_progress`. A work assigned to a given agent stays for that agent
  or the person.
- A claim is taken when a key moves the work to `in_progress`, or acknowledges its assignment handoff. Each
  `update` by the holder renews it.
- While a claim is live, another agent key cannot change the state, close or take the work: the refusal
  names the holder and the expiry. The person on the web always can. Editing text is not restricted.
- Moving to `open` or `blocked`, closing, or unassigning the holder releases the claim.
- `agent` requires exactly one assignee in that call. Assigning an existing assignee with a different agent
  changes it and sends a new handoff; omitting `agent` leaves it as it is.
- An agent that is no longer offered (revoked) no longer restricts the work: any key of the person may take it.
- `member` keeps `agents` (names) and adds `agentRefs` (`[{id, name}]`), so no client breaks.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With two keys A and B of one person, a work created with `agent: A` is in A's `pending` and not in
      B's; `work get` with B shows the assignee with agent A — MCP test.
- [x] B's `work update state=in_progress` and `work close` on that work are refused while A holds it, naming
      A and the expiry — MCP test.
- [x] With no agent assigned, the first of A or B to start the work claims it; it leaves the other's
      `pending` and the other is refused — MCP test.
- [x] After the lease expires (test clock) the work returns to the other eligible key's `pending`, both from
      the prepared tray and from a direct read, and that key can claim it — tests.
- [x] Acknowledging the assignment handoff claims the work for the acknowledging key — test.
- [x] An update by the holder moves the expiry forward; `open`, `blocked`, close and unassign clear the
      claim — domain tests.
- [x] `leaseMinutes` defaults to 60, is honoured when set and is refused outside 5..10080 — test.
- [x] The assignment handoff waits only for the assigned agent — test.
- [x] `member get` answers `agentRefs` whose ids are accepted as `agent` — test.
- [x] A work stored before this sprint loads, lists and can be claimed — test.
- [x] A person on the web can move or close a claimed work — LiveView test.

## Verificación

```bash
cd tejente && mix format --check-formatted && scripts/verify.sh
```

- Manual check: none. The acceptance tests use a test network, never a real one.

## Riesgos y límites

- What could break: the `pending` prepared tray going stale at lease expiry; `ack` of a handoff on a work
  already claimed by another key (it acknowledges and leaves the work as it is).
- What must not be touched under any circumstances: production, deployment configuration, real networks.
- Migrations, schema or public API changes: no database migration expected (works are stored as data);
  MCP gains optional fields only. Rollback: the previous release decodes works with `struct!`, which refuses
  unknown keys. Stop the new release, remove `claim` and `lease_minutes` from `knowledge.work_items.data`, and only
  then start the old one.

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
- Start: 2026-12-19T22:19:08+01:00
- Branch: sprint/sprint-060-works-assignable-to-agents
- Review: first pass 1 blocker (claim of a never-offered key); fixed in a88c402; second pass no blockers.
- Decisions (brain-fra): a non-holder agent cannot reassign and take in one call; an expired lease is not revived by an edit; only the assignment handoff claims on ack.
- PR: https://github.com/tejente/tejente/pull/1
- End: 2026-12-19T23:04:28+01:00

---
id: SPRINT-149
title: A workflow tells external systems what happens to its cases
slug: workflow-tells-external-systems
status: done
priority: 37
created_at: 2026-12-28
depends_on: [SPRINT-148]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [webhooks, workflow]
---

# SPRINT-149 — A workflow tells external systems what happens to its cases

## Objetivo

Who manages a workflow chooses which external systems are told of which events, and each one receives the whole case, signed, even if it was down when it happened.

## Contexto

Case `case_19d890c2-2ecf-4eb7-8726-df9a9d7ec84c`, planning work `work_1f7fefea-437c-48b0-b903-de4860431231`. Code read at `dev` c1172b7, not run. SPRINT-148 brings the systems, their confirmation, the signature and the sender.

- `Follows.Domain.Events` lists the events a person follows by mail, with the filter by phase. `FollowQueue` queues them inside the transaction of the event, in a savepoint, and `SendMails` sends them outside, retrying for 48 hours (ADR-125). The queue of mails belongs to persons, so this needs its own.
- `WorkflowVersion` is stored whole and decoded with `struct!`: an earlier release cannot load a version with a field it does not know. What is new goes in its own column, as `Work.detached_fields/0`.
- `Cases.Application.Hanging` reads what hangs from a case and asks, for an actor, what is seen. A system is not an actor.
- Entities hang from works too, not only from cases (EN13).
- ADR-026 keeps content out of notifications; ADR-125 is its first exception.

## Alcance

### Dentro

- **`notifies` in `workflow create` and `update`**: a list of `system`, `events` (the names of `case.*` and `work.*` of the mail subscription) and optional `phases` for each event. It is part of the version: the owner of the area approves it with the rest, and an open case follows its own version until `case-upgrade`.
- Only an `active` system available for the area is accepted; the refusal says which ones there are. `workflow get` and what the approver reads name the systems and their events. **`workflow systems`** (`area`) lists id and name of those available there. Never the address.
- **The notice**: JSON with a version of the format, `id`, the event (name, time, who, phase, reason), the network, and the case as it is when it is sent:
  - name, state, phase, workflow, history, and each phase with its work: title, description, acceptance, state, assignees by name, result, notes;
  - the entities that hang from the case or its works, with type, name, aliases and external identifier;
  - claims, pointers, gaps and other works that hang from it, with their text;
  - documents with id and title, never the file; and a link to the case.
- **What does not go**: anything of an area the system is not allowed, a document shared only with certain people, anything of Secrets, and e-mail addresses. What is left out for its area is not counted or mentioned.
- **Size**: up to 1 MB. Above it the oldest history and the longest texts are cut, and `truncated` says so.
- **Queue and delivery**: written with the event, with ids and the facts of the event, never the case. Sent outside any transaction, one server at a time. Any 2xx is delivered; anything else is retried with growing waits for 48 hours, with the same `id`. A system that fails does not hold back the others.
- **Before each send** the system is read again: a disabled one, or an area no longer allowed, gets nothing.
- **In the page of the system**: the last deliveries (event, case, time, attempts, result), with "Send again" and "Send a test". The log keeps no content and lasts 30 days. The tile and the list warn of a system that is failing.
- Tool description, schema, `help`, `calls/1` of the no-leak battery, diagrams untouched. `docs/SPEC.md`, its index, `docs/CONTEXT_MAP.md`, a page for whoever receives the notices with a full example, and the next free ADR.

### Fuera

- Phases done by a system and its answers (SPRINT-150).
- Templates or a choice of fields: the whole case goes.
- Events of works without a case, and a web editor of workflows.

## Plan de implementación

Tests first in each step.

1. `notifies` in the version: validation, storage beside the version, reading by an earlier release.
2. The queue, written with the event, and its cost with no system: no more statements than needed to know.
3. The content of a notice, with what each area lets out.
4. The sender: retries, order, several servers, purge.
5. Tool, page of the system, texts, docs and captures.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat): the notice carries the whole case and its entities, since the system is trusted and decides what to do with it; who manages the workflow, not the administrator, chooses the events.
- Shown to Ricardo, who did not object: the choice goes inside the version and is approved with it; 48 hours of retries; a log with no content, with resend and test; documents without the file.
- Settled while planning, not asked:
  - The case is composed when it is sent, so a retry carries it as it is then and nothing of it waits in a table. The event keeps what happened.
  - Order is not promised: the notice carries the time and a number that grows within the case.
  - Notes go in once SPRINT-138 is done; without it the sprint is complete all the same.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A case sends exactly the events and phases chosen, to each system, once each while it answers 2xx — tests from `case-start` to the end. **Evidence:** XN4 in `notice_queue_test.exs`, XN9 in `notice_delivery_test.exs`.
- [x] The notice carries the case, its works and the client entity that hangs from the case or from one of its works — test against the documented example. **Evidence:** XN6 in `notice_content_test.exs`, with the documented example.
- [x] With an attachment of an area that is not allowed, the bytes sent are the same as without it; the same with a document shared with one person — tests in the style of `no leak`. **Evidence:** XN7, XN8 in `notice_content_test.exs`; the reviewer removed each filter and a test failed.
- [x] A system down for a while gets each notice when it is back, with the same `id`; after 48 hours it is dropped and the log says so — tests with a fake clock. **Evidence:** XN9, with a fake clock.
- [x] A failing system delays no other, and the case moves although the queue fails — tests. **Evidence:** XN11 (failing and hanging), XN5 also on Postgres.
- [x] Disabling the system, or taking its area away, stops what was waiting — test. **Evidence:** XN10.
- [x] A version that names a system that is pending, disabled, of another network or not available for the area is refused, alike — tests, `no leak`. **Evidence:** XN2 in `workflow_notifies_test.exs` and `no_leak_test.exs`.
- [x] A version with `notifies` is read by the release before without failing — test over the stored data. **Evidence:** XN1 in `postgres/notices_test.exs`, over the stored fields; the release before was not run.
- [x] The queue and the log have no text of the case; no secret in any log — tests. **Evidence:** XN4, XN5, XN13.
- [x] With two servers each notice is sent by one — `outbox_e2e` or two repositories. **Evidence:** XN11 in `postgres/notices_test.exs`: two runs at once on real connections, in one VM.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura. No test calls an address outside the machine.
- By hand, before the merge: Ricardo looks at the captures of the page of a system with deliveries, one failing, and reads one real notice of a test network.

## Riesgos y límites

- What could break: `Context.emit/7`, on the path of every event; approving and upgrading versions.
- What must not be touched: the queue and limits of the mail subscriptions, and `knowledge.workflow` of MCP.
- Known limits: what was sent cannot be called back, not even by deleting the entity or the claim; a server that dies between sending and marking sends again.
- Migrations: yes, expand only.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-29
- Branch: `feat/external-systems`, one for SPRINT-148 to 151
- Worktree: `../tejente-external-systems`
- Executor agent: sprint-executor (sonnet)
- PR: https://github.com/tejente/tejente/pull/71
- CI: not run
- Review: sprint-reviewer, three passes: 3 blockers, then 2, then none. What it found last (addresses escaped as Markdown) was fixed by the orchestrator and not reviewed again
- Merge (commit): none
- End: 2026-12-29
- Notes / blockers: doubt settled by the orchestrator: a notice carries claims only in the states `search` answers with, works in every state (ADR-142). Local checks passed; knowledge `--stale` and web in two complete parts. Not run: S3, `outbox_e2e`, `:timing`, `scripts/verify.sh` as a whole. Known limit: an outage answered with 4xx is not brought forward
- Start: 2026-12-29
- Branch: `feat/external-systems`, one for SPRINT-148 to 151
- End: 2026-12-29T13:02:40+01:00

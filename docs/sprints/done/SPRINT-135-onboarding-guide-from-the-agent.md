---
id: SPRINT-135
title: "Onboarding 2/2: the agent leads a new network to its first useful answer"
slug: onboarding-guide-from-the-agent
status: done
priority: 56
created_at: 2026-12-27
depends_on: [SPRINT-134]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [onboarding, mcp, knowledge]
---

# SPRINT-135 — Onboarding 2/2: the agent leads a new network to its first useful answer

## Objetivo

In a new network the administrator's agent offers, once connected, to get a first useful answer and then to bring in a second person; whoever joins a network gets one short orientation. A "no" ends it, and a network in use hears nothing else.

## Contexto

Requested by Ricardo on 2026-12-27. Case `case_f4095201-fd1c-4d48-9a23-ad6be666ea59`, planning work
`work_ec168f92-6247-4e8b-bb46-892bc2a01c37`. Code read at `dev` 3ca7c5a.

- `whoami` (`TejenteWeb.Mcp.Tools.whoami/2`) already adds optional parts, and one that fails is logged and left out (`network_skill/2`, SS19). Follow that pattern.
- The precedent of a "no" kept in a table of its own is `knowledge.skill_refusals` (ADR-085). A new tenant table goes in `TenantGuard` and has row level security.
- Answered searches are in `knowledge.usage_log`: who asked (`actor`), `answered`, `result_ids`. Audit entries do not count (`answer_counts/2`). The network cannot know whether an agent cited the source.
- `networks` stores when a membership was made (`joined_at`, nil for old ones) and when the network was created (`timestamps` of its schema, not in the aggregate).
- A person may have several agents, all acting as the same member.
- Previous decisions to respect: ADR-071 (what the actor cannot read changes none of its answers), ADR-086 (`whoami` suggests, never orders), ADR-085 (house rules need a custom key), ADR-003 (English; the agent speaks the language of its person).

## Alcance

### Dentro

- **A new tool, `onboarding`**, with two actions:
  - `guide`: gives the guide for the caller, that of an administrator of the network (membership `admin` flag) or that of a member, and where they are: `first_answer`, `second_person` or `done`. It always works, also after a "no", after the window or in an old network. It records that this person read it.
  - `decline`: records that this person does not want it. Repeating it changes nothing.
- **`whoami` carries `onboarding`**, `{next, instruction}`, only when there is something to offer:
  - to an administrator, while the network is at most 30 days old, they have not declined and `next` is `first_answer` or `second_person`;
  - to any other person, during the 14 days after joining, until they read the guide or decline, whatever the age of the network. `next` is `orientation`.
- **How the results are worked out**, never stored: `first_answer` is reached when somebody got an answered search with a claim that the caller can read now; `second_person`, when two different members did. Audit entries do not count.
- **The instruction** is one or two sentences: offer it once, in the person's language, without interrupting what they bring; if they say no, call `decline`; one offer at a time, this one before the network skill.
- **The two guides**, as files of the release pinned byte for byte by a fixture, with no text of the network in them. Their text is in this sprint.
- The description of the tool says to use it when the person asks where to start or how the network works. `help` covers it.
- `docs/SPEC.md` (a new block of ids), its index, the next free ADR, `docs/CONTEXT_MAP.md` if a module is added, and the README or guide where they describe the first steps.

### Fuera

- The core of the network skill: a new core would show as pending to every agent that carries it.
- Postponing for some days, progress numbers and any screen.
- New permissions, or changing the ones of the welcome key or of OAuth.
- Sector templates and sample content.

## Las guías

Ricardo reviews these texts. They may be adjusted to the real names of tools and fields, not in what they ask.

### Administrator

```markdown
# First useful answer

Goal: that the network answers a question your person is asked over and over, and then that it answers it to somebody else. Talk in your person's language. One question at a time. Nothing is saved without their yes. If they want to stop, stop.

## 1. The first answer

1. Ask only this: "What do people keep asking you?" A document they paste or point to also works.
2. From what they say, write 3 to 5 criteria: short, one idea each, true today, in their words. Do not fill gaps with your own knowledge: ask. No secrets and no personal data.
3. Use the area `general`, or the one that fits if there are others. Check for duplicates with `propose` and `dryRun`.
4. Show them all together and ask for one yes. Change what they correct.
5. With the yes, `propose` them and approve them with `decide`. If you may not decide, tell them to approve them on the Decide screen of the network.
6. Ask the network that same question with `search`, as a colleague would word it, and answer with it, naming the criterion it comes from. If it does not answer, say so, improve the wording with your person and try again.

## 2. Somebody else

1. Ask who else asks that question. One person is enough.
2. Offer to invite them: with `member` if you may, or on the members screen. Do not invite anybody without a yes.
3. Give your person a message to send them: what the network is, in one sentence, and the exact question to ask their agent once connected.

Then it is done. Say so in one line, and offer the network skill if `whoami` suggests it.

## Later, only when it is needed

- `general` mixes unrelated subjects, or some of it should not be read by everybody: suggest an area of its own.
- Somebody has to do something: `work`. Somebody has to know something to go on: `handoff`.
- The same steps are repeated in every case: `workflow`.
- Rules for every agent: the house rules, which need a custom key that may change them.

If a call says you lack permission, say which one and that it is given when connecting the agent. Do not look for a way around it.
```

### Member

```markdown
# How to use this network

It holds what the company has agreed, with who answers for each thing. Tell your person this in two or three sentences, in their language, and offer to try it with a real question of theirs. Do not give a tour.

- To ask: "ask the network…". You answer with the criterion and where it comes from, or say that it is not known.
- When it is not known: you can leave the question for whoever can answer it (`report_gap`).
- To save something agreed: "save this in the network". You propose it, and whoever is responsible approves it.
- To pass something on to somebody: "tell … through the network" (`handoff`).
- To see what waits for them: "what do I have pending?" (`pending`).

Mention only what fits what they are doing now.
```

## Plan de implementación

Tests first in each step.

1. `knowledge`: the pure rule (role, dates, answers, what is stored → what is offered), the table with its store and contract tests, and the read of who got answers with which claims.
2. Use cases to read the guide, to decline and to discover (the one of `whoami`, read only).
3. The tool, its definition and `help`; `calls/1` of the no-leak battery.
4. `whoami`, with the dates of the network and of the membership coming from `networks` through the web edge.
5. The guides with their fixture, the journey over MCP and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-27 (chat): two results and no phases; a guide on request; 30 days for the administrator; one sentence for 14 days for who joins, also in networks in use; a "no" is final for that person and asking brings it back; nothing saved without approval; no permission widened; he reads the texts before the merge.
- Settled while planning, not asked:
  - Per person, not per agent: saying no to one agent silences the others.
  - The guide needs `knowledge.claim.read`, with no new permission; `decline` too, since it only writes the caller's own answer. In a suspended network `guide` works without recording and `decline` is refused.
  - A member of kind `agent` is offered nothing in `whoami`; it can ask for the guide.
  - Asking for the guide does not undo a "no": `whoami` stays silent.
  - An administrator who reads the guide is still offered the next result until it is reached; a member who reads it is not.
  - Without a joining date, nothing is offered to a member.
  - Outside the windows `whoami` does not read the log of searches.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] In a network just created, `whoami` of its administrator offers `first_answer`; after an answered search, `second_person`; after another member gets an answer, nothing — MCP test.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG3 OG4 a new network offers first_answer, then second_person, then nothing".
- [x] Two agents of the same person count as one person — test.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG3 two agents of the same person count as one person".
- [x] A search that is not answered, or an audit entry, reaches nothing — tests.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG3 a search that is not answered and an audit entry reach nothing"; `tejente_knowledge/onboarding_test.exs`: "OG3 a search that is not answered reaches nothing", "OG3 an audit entry reaches nothing".
- [x] At 30 days it is offered and past them it is not; the same at 14 days for a member; with no joining date nothing is offered — tests with a fixed clock.
  - Evidence: `tejente_knowledge/onboarding_test.exs` (fixed clock): "OG4 at 30 days the administrator is offered and past them is not", "OG5 at 14 days a member is offered the orientation and past them is not" (no date included); `tejente_knowledge/onboarding_rule_test.exs`: "OG4 …", "OG5 …"; `tejente_web/mcp/onboarding_test.exs`: "OG4 OG5 the windows go by the dates of the network and of the membership".
- [x] After `decline` no agent of that person is offered it, the other members still are, and `guide` still works — MCP test.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG2 after decline no agent of that person is offered it, the others are, and guide works".
- [x] A member who joins an old network gets `orientation` until they read the guide or decline — MCP test.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG5 who joins an old network gets orientation until they read the guide or decline".
- [x] An answered search about a claim the caller cannot read changes neither `whoami` nor `guide` — no-leak battery and a test of its own, with a restricted area.
  - Evidence: `mcp/no_leak_test.exs`: "OG7 searches answered only from an invisible area do not move the onboarding guide" and the `onboarding` calls in `calls/1` of `no_leak_world.ex`; `tejente_web/mcp/onboarding_test.exs`: "OG7 a search answered from a restricted area changes nothing for who cannot read it"; `tejente_knowledge/onboarding_test.exs`: the two "OG7 …".
- [x] Outside the windows, `whoami` makes no read of the log of searches — test that counts queries.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG8 outside the windows and after a no, whoami makes no read of the log of searches" (telemetry on the queries).
- [x] A failure in this part is logged and `whoami` answers without it — test.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG8 a failure in this part is logged and whoami answers without it".
- [x] A suspended network and a deleted one behave as decided, and deleting a network deletes its rows — tests.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG9 a suspended network gives the guide without recording and refuses the no", "OG9 deleting a network deletes its rows, and it answers nothing"; `tejente_knowledge/onboarding_test.exs`: "OG9 …"; `contracts/network_data.ex`: "CT6 removes everything of a network…" (in memory and Ecto).
- [x] The guides match their fixture byte for byte and name only tools and actions that the server declares — test.
  - Evidence: `tejente_knowledge/onboarding_test.exs`: "OG10 the two guides match their fixtures byte for byte"; `tejente_web/mcp/onboarding_test.exs`: "OG10 the guides name only tools and actions that the server declares".
- [x] Over MCP, following the administrator's guide with a key of `read`, `write` and `decide` and no permission on areas: propose, approve, search and be answered; a second member asks and is answered; `whoami` falls silent — journey test on a simulation network.
  - Evidence: `tejente_web/mcp/onboarding_test.exs`: "OG1 OG3 following the administrator's guide, a second person asks and whoami falls silent" (network created with its first area, key of the OAuth scopes `read write decide`).
- [x] The migration goes up and down and `mix ddd.check_migrations` passes — command.
  - Evidence: `MIX_ENV=test mix ecto.rollback -r Tejente.Knowledge.Shared.Infrastructure.Repo --step 1` then `mix ecto.migrate`: "Migrated 20270111100000" both ways; `mix ddd.check_migrations`: "lint, lock, shape, drift, events — no issues".

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo reads both guides and tries them with a real agent in a disposable network, never `red-de-pruebas`, in Spanish: accepting it, saying no, and asking later where to start.
- Expected result: one question, one approval and an answer that names its criterion; after the no, no more offers.

## Riesgos y límites

- Who ignores the offer without saying no may be offered it again in another session until the window ends: `whoami` cannot know that it was offered.
- What could break: the cost of `whoami`, called on every connection.
- What must not be touched: the network skill, its core number and its fixture.
- Migrations: yes, a new table, expand only. An earlier release does not read it; rolling back leaves it unused.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-onboarding-and-cases
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-134 to 137, `feat/onboarding-and-cases` to `dev`
- CI: not run
- Review: sprint-reviewer, one blocker (a hidden claim could move the progress through old log entries), fixed in 3592a83 and read by the orchestrator
- Merge (commit): none
- Notes / blockers: decision on a doubt: searches recorded before this release do not count (ADR-130). Local tests with --stale; not run: S3, outbox_e2e, CI, scripts/verify.sh as a whole. Pending before the merge: Ricardo reads both guides and tries them with a real agent.
- Start: 2026-12-27T21:56:09+01:00
- Branch: feat/onboarding-and-cases
- End: 2026-12-27T22:34:29+01:00

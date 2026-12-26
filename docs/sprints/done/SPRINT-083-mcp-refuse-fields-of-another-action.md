---
id: SPRINT-083
title: "MCP: refuse the fields of another action"
slug: mcp-refuse-fields-of-another-action
status: done
priority: 50
created_at: 2026-12-21
depends_on: [SPRINT-081, SPRINT-082]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [mcp]
---

# SPRINT-083 — MCP: refuse the fields of another action

## Objetivo

A tool with several actions refuses a field the called action does not use and says which one to use, so an agent never believes a filter or a change was applied when it was ignored.

## Contexto

- Case `case_965140b4-18f5-48d7-88d1-6b8adea28417`, planning work `work_27fab2ba-d74b-4a36-b3ea-8d1f046b1516` (agreed design).
- Code read at `dev` d273b71. Read what earlier sprints merged before touching shared files.
- Seen on the deployed 0.5.0+build.2: `work search` with `state: "blocked"` answered 10 open works; `states: ["blocked"]`, none, which is right. `state` belongs to `update`.
- Cause, read and not executed: `TejenteWeb.Mcp.Input` closes the keys to the schema of the tool (IE1, IE5), not to the action.
- Each `help` entry lists the required and optional fields of every action. MC24 only checks that a field appears in some action, not that each list is complete.
- SPRINT-080 and SPRINT-081 move those entries to one module per tool: read them at their new place.
- ADR-049 (input errors that teach), ADR-053 (`help`), ADR-093 (converter derived from the schemas).
- Seen while moving the definitions in SPRINT-081 (not a full audit; check each one against the code):
  - The code reads them and the action does not list them: `reason` in `member remove`, `agent` in `skill get`,
    `reason` in `decide approve` (dismissing a dispute).
  - `manage_areas` `create`, `update` and `retire` take `id` or `areaId`; each action lists only one.
  - Existing tests send them, no list has them and the server ignores them: `requestId` in `skill report`,
    `entity get` and `entity search`; `reason` in `decide close_gap`.
  - Existing tests also send, perhaps on purpose to be refused: `dropLinks` in `decide reject`, `handoffId` in
    `handoff inbox`, `actorId` in `member list`, `tool` in `pointer update`, `phase` in `work create`.

## Alcance

### Dentro

- Audit the field lists of every action of every tool with a selector (`action` or `mode`) against what its code reads, and correct the wrong ones.
- `Input` refuses, as `invalid_input`, a field that is in the schema but not in the lists of the called action. The message names the field, the action and the closest field of that action, or the action the field belongs to.
- The fields of an action come from its `help` entry; no second list.
- `requestId` stays accepted in every action of a tool that has it.
- A hint for `state` in `work search`: it is `states`, a list.
- Spec (next free IE id), a note in the next free ADR, and the `help` conventions.

### Fuera

- Tools without a selector: their input is already closed.
- Splitting schemas by action or changing `tools/list`; accepting synonyms.
- What any use case does with the fields it takes.

## Plan de implementación

1. Audit first, one row per tool and action: fields the code reads, fields `help` lists, difference. The table goes in the PR.
2. Correct the lists, with a test for each correction.
3. Tests of the refusal over MCP, see them fail; then the check in `Input`.
4. Run every example of `help` and the whole MCP suite against the new check.
5. Spec, ADR and conventions.

## Decisiones ya tomadas

User, 2026-12-21:
- A field of another action is refused, not ignored, although calls that work today with extra fields will fail.
- It goes after SPRINT-081.

Settled while planning:
- `requestId` in a read is accepted: it changes nothing in the answer and agents may send it out of habit.
- An unknown or missing action keeps its present error; the fields are checked only for a known one.

User:
- 2026-12-21, later: merge automatically when CI is green (it replaces the review by a person before the merge).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `work search` with `state` fails with `invalid_input` and names `states` — test over MCP that fails on the code before this sprint.
- [ ] For every tool with a selector, a field of the schema that the action does not list is refused — test generated from the `help` entries.
- [ ] Every field an action lists is accepted by the input check — test generated from the `help` entries.
- [ ] Every `help` example still passes the check — existing help test.
- [ ] `requestId` in a read is accepted — test.
- [ ] The audit table covers every action of every tool with a selector — PR review.
- [ ] Existing MCP tests pass; each one changed is listed in the PR with the reason — diff review.
- [ ] `tools/list` is unchanged — compared before and after, result in the PR.

## Verificación

Inside `tejente/` with the test database reachable (`mix deps.get` first: the checkout may miss `resvg`):

```bash
scripts/verify.sh
```

## Riesgos y límites

- A field missing from a list would refuse a right call: the audit comes before the check, and the independent review checks it.
- Agents that send extra fields start to get an error: say it in the PR so it reaches the release notes.
- A refusal must not reveal anything about areas or permissions: it depends only on the tool, the action and the field names.
- What must not be touched under any circumstances: real networks and production.
- Migrations or schema changes: none. Reverting the PR restores the old behaviour.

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
- Start: 2026-12-22T02:16:27+01:00
- Branch: sprint/sprint-083-mcp-refuse-fields-of-another-action

## Executor notes

- The check reads the `help` entry of the tool (`Definitions.help/1`); there is no second list. `pending` and
  `list_areas` have `action: diagram`, so they count as tools with a selector: their entries list the call without
  action as an action with no name, and MC13 (help actions against the enum) skips it.
- `decide close_gap` never read `reason`, but `pending` listed it in `needs`: completing that `closesWith` would
  now fail, so `pending` no longer asks for it. A test checks that no `closesWith` sends a refused field.
- DG16 said `summary`, `limit` and `cursor` do not apply to the picture: they were ignored and are now refused.
- `handoffId` in `handoff inbox` is read (it filters), so it is listed, not refused.
- Residual: fields that depend on a second selector (`entity types` `op`, `role preview` `change`) and on
  `visibility` in `manage_areas update` are still accepted and ignored within their action.
- For the release notes: an agent that sent a field its action ignored now gets `invalid_input`.
- PR: https://github.com/tejente/tejente/pull/30
- End: 2026-12-22T02:41:44+01:00

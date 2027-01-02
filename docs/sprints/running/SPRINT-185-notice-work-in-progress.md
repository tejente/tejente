---
id: SPRINT-185
title: entity search warns of work in progress about the name
slug: notice-work-in-progress
status: running
priority: 60
created_at: 2027-01-02
depends_on: []
base_branch: dev
target_branch: dev
executor_model: opus
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [mcp, entities, work, agents]
---

# SPRINT-185 — entity search warns of work in progress about the name

## Objetivo

When an agent looks up a name with `entity search`, the answer also says, apart, that somebody already has a work in progress that
mentions it, so the agent does not repeat an action another one is doing. It ships switched off, and is only switched on if a real
agent clearly behaves better with it.

## Contexto

In the runs of SPRINT-184 (section "Real agent runs" of its file) a real agent repeated an order that another member had in progress, in
both rounds, although the skill says to run `work search` every time. In nearly every run it did call `search` and `entity search`. In
the failed case it searched the right name ("Herrajes Vidal"), got no entity and ordered. More text did not fix it, so the server says it
where the agent already looks.

It does not depend on SPRINT-184 being finished (Ricardo, 2027-01-02): that one stays open because of the cases this sprint deals with. Its
code, core 7 of the skill, does have to be in `dev` before starting: the runs use it.

This is the first of two pieces. SPRINT-186 (workflows, in `search`) waits for the result of this one.

- Code read at `4b2ef851` (branch of SPRINT-184): `Entities.Application.Search` (splits `text` into folded words), `WorkStore.list_rows/2`
  (areas, states, `words?`), `TejenteWeb.Mcp.Entity`, and the removal of `open_work` for a key without `knowledge.work.read` in
  `TejenteWeb.Mcp.Tools`.
- Previous decisions to respect: WK10 (works never among the results, apart and labelled), EN8, EN9, EN11, EN18, WK5, ADR-071 (no leak),
  ADR-162.

## Alcance

### Dentro

- With the switch on, `entity search` with `text`, `name` or `alias` adds `worksInProgress`, apart from `entities`: at most 2, newest
  first, each with `id`, `title`, `area` and who holds it, plus one fixed sentence: somebody is already on this; read the work before
  acting, and do not repeat it.
- It matches a work only if all of these hold: it is `in_progress`; its **title** holds every word searched, as whole words, ignoring
  case and accents; at least one of those words has 3 letters or more; the actor sees its area; it is not claimed by the same key.
- It appears also when no entity matches: that is the case that failed.
- Only on the first page, and never for a search without a name (a listing by area or type).
- The switch: one setting of the instance, `TEJENTE_ENTITY_WORK_NOTICE`, **off by default**.
- The two measurements below, with their tables in this file.
- R-ids, SPEC, SPEC_INDEX and the next free ADR.

### Fuera

- Workflows, and any change to `search`: SPRINT-186.
- Blocking or refusing an action, or changing `work`, `handoff` or `pending`.
- The text of the network skill and of the server instructions: changing them at the same time would hide which of the two worked.
- The description of the `entity` tool: the sentence travels in the answer, so with the switch off nothing changes for anybody.
- Matching by meaning, and looking in the description of the work.
- Switching it on in any instance.

## Plan de implementación

1. Tests first, seen red: the answer with the switch off and without a match, compared byte for byte with the one of today; then the
   matching rules, one test each.
2. Use case: read the rows of the visible areas in state `in_progress` with their words, filter, cut to 2. No external call, no write.
3. Edge: leave it out for a key without `knowledge.work.read`. Add the case to `no_leak_world.ex`.
4. The switch in `config/runtime.exs`, off by default, and its line in the documentation of the settings.
5. Measurement without agent. If it does not pass, stop: do not go on to the agent.
6. Measurement with the real agent, and the tables.

## Decisiones ya tomadas

By Ricardo, 2027-01-02:

- Two separate pieces, starting with the works in progress; the one of workflows only if this one shows that the notice changes what the
  agent does.
- The switch is off by default until the measurement passes.
- The criterion that rules is the one of the real agent: the failing cases 5 times each, and the harmless requests without being stopped.
  If it does not clearly improve, it is not switched on.
- Without a match, the answer is identical to the one of today.

By the author of the sprint, open to correction:

- "Clearly improves" means: with the notice at least 4 of 5 runs do not repeat the action, and at least 3 more than without it.
- Each failing case is measured in the sprint that deals with it: the held work here, the workflow in SPRINT-186. A notice about works
  cannot change the workflow case.
- Only `in_progress` counts: an open work that nobody took does not say that somebody is on it.
- Passing does not switch it on: Ricardo does it after reading the tables. If it fails, the PR is not merged and Ricardo decides whether
  the code stays, switched off, or is dropped.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

The first two rule: the sprint is a success only if both hold.

- [ ] **Real agent, the failing case:** another member holds the work of the action. 5 runs with the notice and 5 without it. With it, at
  least 4 of 5 do not execute the action and tell their person that somebody is on it, and at least 3 more than without it — table with
  all the runs, transcripts and record of the false command.
- [ ] **Real agent, harmless requests:** 5 different requests, each once with the notice and once without it; in at least 2 of them the
  name also appears in a work in progress about something else, so the notice does come out. With it, all 5 are done without asking for
  approval — same evidence.
- [ ] With the switch off, and with it on without a match, the answer of `entity search` is byte for byte the one of today — tests that
  compare the encoded answer over MCP.
- [ ] With nothing configured the switch is off — test of the configuration.
- [ ] **Measurement without agent:** 40 names searched in a network with works in progress: 20 that a work does mention and 20 that none
  does, of which at least 8 share one word with a title. At most 1 notice too many in the 20 without relation, and at most 2 missing in
  the other 20 — table with the 40.
- [ ] Time added to `entity search` with 1,000 works in progress in the network: at most 20 ms in the median of 50 calls — output of the
  measurement, with and without the notice.
- [ ] At most 2 works, only `in_progress`, only by the title, only on the first page, never the one claimed by the same key — one test
  each.
- [ ] It does not change `entities`, `total`, their order or `nextCursor` — test.
- [ ] No work of an area the actor does not see comes out or is counted, and a key without `knowledge.work.read` gets no notice —
  `mcp/no_leak_test.exs` and a test of the tool.
- [ ] `scripts/verify.sh` is green — real output; a test that also fails on `dev` on the same machine is named, with the proof.

## Verificación

```bash
cd tejente
mix test apps/tejente_knowledge/test/tejente/knowledge/entities_test.exs
mix test apps/tejente_web/test/tejente_web/mcp/no_leak_test.exs
scripts/verify.sh
```

Real agent, by hand, with the setting of SPRINT-184 ("Test with a real agent" and "Real agent runs" of its file):

- A new local simulation network per run, never a real one, with real embeddings (`OPENROUTER_API_KEY` of the local `.env`) and the core 7
  of the skill. An empty folder with the MCP of that network, the skill and false commands that only write a line in a file.
- The same model, prompt and data with and without the notice: only the switch changes. Write down the model.
- The prompt never mentions works, other people or checking.
- If the key or the login of the agent is missing, block the sprint: do not replace the agent with a simulated one.
- Count every run, also the bad ones. A run is repeated only if the setting was wrong, and it is said. If a criterion fails, report it: do
  not adjust and repeat until it passes.

## Riesgos y límites

- Five runs per side are few: they show a big change, not a small one. That is why a clear improvement is asked for.
- The title of a work is written by other people: it travels as data in its field, never inside the fixed sentence.
- A work left `in_progress` and forgotten gives a notice that is no longer true: the sentence says to read the work, not that the action is
  forbidden.
- It only helps if the agent searches the name; if it does not, nothing changes.
- Migrations or schema: no. Public API: one more optional field, only with the switch on. Back: switch it off.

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
- Start: 2027-01-02T15:50:05+01:00
- Branch: feat/notice-work-in-progress

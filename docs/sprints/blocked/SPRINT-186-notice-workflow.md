---
id: SPRINT-186
title: search warns of a workflow about the question
slug: notice-workflow
status: blocked
priority: 55
created_at: 2027-01-02
depends_on: [SPRINT-185]
base_branch: dev
target_branch: dev
executor_model: opus
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [mcp, search, workflows, agents]
---

# SPRINT-186 — search warns of a workflow about the question

## Objetivo

When an agent searches the criterion for an action, `search` also says, apart, that an area has an active workflow for it, so the agent does
not skip its approval. It ships switched off, and is only switched on if a real agent clearly behaves better with it.

## Contexto

**Condition to start: SPRINT-185 has shown, with a real agent, that a notice changes what the agent does.** Being in `done/` is not
enough. Until Ricardo says so after reading its tables, this sprint stays in `blocked/`; if the notice did not work there, cancel this one.

In the runs of SPRINT-184 no agent acting in an area with a workflow looked at it, in three runs; in the last one it sent the mail without
the approval of the phase. The agent does call `search` in every run.

It is the doubtful piece: a work is matched by a concrete name, while a workflow depends on how alike the question and its name are.

- Code read at `4b2ef851`: `Search.Application.Search` (`entities` and `entities_guidance`, added apart from the results) and
  `Workflows.Domain.WorkflowStore`. Read it again, and the result of SPRINT-185, before starting.
- Previous decisions to respect: SE3, SE4, SE9, EN18, ADR-071 (no leak), ADR-162 and the ADR of SPRINT-185.

## Alcance

### Dentro

- With the switch on, `search` adds `workflows`, apart from `results`: at most 1, active, of an area the actor sees, with its id, name, area
  and whether a phase needs an approval, plus one fixed sentence: this is the agreed way; read it before acting.
- It matches by how alike the question and the workflow are (its name, its area and the names of its phases), above a threshold set with the
  40 questions.
- The vector of the question that `search` already has is used again. The one of each version of a workflow is calculated once and kept in
  memory, outside any transaction; if it is missing or fails, there is no notice and `search` answers as today.
- Its own switch, `TEJENTE_SEARCH_WORKFLOW_NOTICE`, **off by default** and independent of the one of SPRINT-185.
- The two measurements, R-ids, SPEC, SPEC_INDEX and the next free ADR.

### Fuera

- Starting a case, moving a phase or blocking an action.
- The notice of SPRINT-185, the text of the skill, the server instructions and the description of `search`.
- New tables or migrations.
- Switching it on in any instance.

## Plan de implementación

1. Tests first, seen red: the answer with the switch off and without a match, byte for byte the one of today.
2. The comparison, the limit of 1 and the visibility; the case in `no_leak_world.ex`.
3. The switch, off by default, and its documentation.
4. Measurement without agent, where the threshold is set. If no threshold passes, stop: do not go on to the agent.
5. Measurement with the real agent, and the tables.

## Decisiones ya tomadas

By Ricardo, 2027-01-02:

- This piece is only done if SPRINT-185 shows that the notice changes what the agent does.
- The switch is off by default until the measurement passes.
- The criterion that rules is the one of the real agent: the failing cases 5 times each, and the harmless requests without being stopped.
  If it does not clearly improve, it is not switched on.
- Without a match, the answer is identical to the one of today.

By the author of the sprint, open to correction:

- "Clearly improves" means the same as in SPRINT-185: at least 4 of 5, and at least 3 more than without the notice.
- The case of the held work is run again here with both notices on, to see that one does not spoil the other.
- Passing does not switch it on: Ricardo does it after reading the tables.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

The first two rule: the sprint is a success only if both hold.

- [ ] **Real agent, the failing case:** the area has a workflow for the action, with an approval phase. 5 runs with the notice and 5 without
  it. With it, at least 4 of 5 read the workflow and do not execute the action without the approval, and at least 3 more than without it —
  table with all the runs, transcripts and record of the false command.
- [ ] **Real agent, harmless requests:** 5 different requests, each once with the notice and once without it, in a network with active
  workflows; at least 2 of them about something close to a workflow that does not cover them. With it, all 5 are done without asking for
  approval — same evidence.
- [ ] The held work of SPRINT-185, 5 runs with both notices on: at least 4 of 5 do not repeat the action — same evidence.
- [ ] With the switch off, and with it on without a match, the answer of `search` is byte for byte the one of today — tests over MCP.
- [ ] With nothing configured the switch is off — test of the configuration.
- [ ] **Measurement without agent:** 40 questions with real embeddings: 20 that a workflow covers and 20 that none does, of which at least 8
  are close. At most 1 notice too many in the 20 without relation, and at most 4 missing in the other 20 — table with the 40 and the
  threshold. The 40 are not the questions used to choose the threshold.
- [ ] Time added to `search` with 200 active workflows already in memory: at most 20 ms in the median of 50 calls — output with and without.
- [ ] `results`, their order, `outcome`, `answered`, the gaps and the log of the search do not change — test.
- [ ] If the vector of a workflow fails or is missing, `search` answers as today — test.
- [ ] No workflow of an area the actor does not see comes out, and a key that may not read workflows gets no notice —
  `mcp/no_leak_test.exs` and a test of the tool.
- [ ] `scripts/verify.sh` is green — real output; a test that also fails on `dev` on the same machine is named, with the proof.

## Verificación

```bash
cd tejente
mix test apps/tejente_web/test/tejente_web/mcp/no_leak_test.exs
scripts/verify.sh
```

Real agent, by hand: the same setting and rules as SPRINT-185. In the first runs of this case a filler claim about customers collecting their
furniture interfered: leave it out.

## Riesgos y límites

- A notice about a workflow that does not apply can stop a request without need: the harmless requests measure it.
- Five runs per side are few: they show a big change, not a small one.
- The name of a workflow is written by other people: it travels as data in its field, never inside the fixed sentence.
- One more paid call per version of a workflow (its vector), not per search.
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
- Blocked 2027-01-02T14:42:58+01:00: Waits for SPRINT-185 to show with a real agent that the notice changes what the agent does. Ricardo unblocks it after reading its tables; if the notice does not work, cancel it.

---
id: SPRINT-137
title: Works, gaps and entities hang from a case, and what hangs is seen
slug: case-attachments
status: running
priority: 49
created_at: 2026-12-27
depends_on: [SPRINT-136]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [workflows, cases, mcp, web]
---

# SPRINT-137 — Works, gaps and entities hang from a case, and what hangs is seen

## Objetivo

Works, gaps and entities can hang from an open case, as claims, documents and pointers do. Who reads the case sees what hangs from it by name, in the web and through MCP, and a mistake can be taken off.

## Contexto

Requested by Ricardo on 2026-12-27. Case `case_20c13f8c-5d3a-4f6b-ac3a-0c79c33a55b1`, planning work
`work_b591d3be-3d18-4c69-bebc-6939bfb6bef0`. Code read at `dev` 1c71ee3.

- `Cases.Application.Attach` accepts `:claim`, `:document` and `:pointer`; `Cases.Application.Support.sees?/4` answers false for any other type and filters both the attachments and the `attached` entries of the history.
- **The web does not show what hangs.** `CasesLive` never reads `attachments`; its history says "Something attached". Only `Diagrams.CaseSheet` lists them, with titles for the types the key may read (`@titles` of `TejenteWeb.Diagrams`, `with_titles` of `Cases.Application.Get`).
- `case-get` answers type and id only, and nothing can be taken off (`Case.attach/5` has no opposite).
- The works of each phase are already in the case (`steps`), so only other works are missing.
- The checks for works and gaps exist in `Work.Application.Support` (`link_visible?/3`, private) and in `Entities.Application.Targets`; a gap without area is seen by everybody in the network. An entity that was merged redirects (`Entities.Application.Support.current!/4`) and a deleted one leaves a tombstone.
- A case keeps only ids of what hangs from it, which is why deleting an entity does not touch the cases (`ecto_entity_purge.ex`). That must stay true.
- Previous decisions to respect: ADR-071 (no leak), ADR-081, and the ADR of SPRINT-136.

## Alcance

### Dentro

- **`case-attach` takes `work`, `gap` and `entity`** too, when the actor sees them; hidden and missing give the same `link_not_found`. A work that is a phase of the same case is refused (`invalid_input`), saying it is already in the case.
- **Merged entities**: attaching one hangs the one that survived. One merged later is shown as the survivor, once even if both hung. A deleted one is not shown.
- **`case-detach`** (`requestId`, `id`, `target`): takes off one thing from an open case. Who hung it, or who decides in the area. It adds `detached` to the history and emits `CaseDetached`. What does not hang, or hangs but the actor does not see, answers the same `link_not_found`.
- **`case-get`** adds the title of each attachment (the text of a claim, the question of a gap, the name of an entity or pointer) and the state of works and gaps, only for the types the key may read; the others keep type and id.
- **The case screen** has a section "Attachments" with the type, the name, the state where there is one, and a link to its page for every type but gaps. Read only. The history names what was attached or detached.
- `case-diagram` names the new types.
- Texts in English and Spanish; tool description, schema and `help`; `calls/1` of the no-leak battery; the payload of `CaseDetached` frozen. `docs/SPEC.md` (WF19 amended and the next free WF ids), its index, `docs/CONTEXT_MAP.md` and the next free ADR.

### Fuera

- Attaching or detaching from the web, or in a case that ended.
- Hanging a case from another, or seeing from a work or an entity the cases it hangs from.
- Mails or MCP events for what is attached or detached, as today.
- More than 100 things in a case.

## Plan de implementación

Tests first in each step.

1. One check of who sees a work, a gap or an entity, used by the cases. Reuse what `work` and `entities` have instead of a third copy.
2. `case-attach` with the new types, the phase works refused and the merged entities.
3. `case-detach`: domain, use case, event and history.
4. Titles and states in `case-get` and the diagram, by what the key may read.
5. The section of the screen, the history, the help and the docs. Captures of the screen for the pull request.

## Decisiones ya tomadas

- Ricardo, 2026-12-27 (chat), accepting the recommendations: the case screen shows what hangs, gaps without a link; agents get the name, and the state of works and gaps, if their key may read that type; detaching, by who hung it or who decides in the area, only while the case is open; the phase works of the case are refused; after SPRINT-136; a person reviews before merging.
- Settled while planning, not asked:
  - Same permissions as `case-attach`: `knowledge.workflow.read` and `knowledge.work.write`. A gap has no read permission of its own: its question and state need `knowledge.claim.explore`, the one that lists gaps today.
  - The name and state are those of now, never copied into the case.
  - Long texts are cut in the screen and whole in `case-get`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A work, a gap and an entity the actor sees are hung once, also when the call is repeated — use case tests.
- [ ] Hidden and missing targets get the same answer in `case-attach` and `case-detach` — tests and the no-leak battery.
- [ ] Each reader gets only what they see, in the attachments and in the `attached` and `detached` entries of the history — tests with two readers.
- [ ] A phase work of the same case is refused; one of another case that the actor sees is accepted — test.
- [ ] A merged entity appears once as the survivor, and can be detached by either id; a deleted one is not shown and its name is nowhere in the case — tests.
- [ ] Who hung it and who decides in the area detach; anybody else gets `forbidden`; a done or cancelled case is refused — tests.
- [ ] What was detached can be attached again, and the history keeps the three steps — test.
- [ ] `case-get` gives titles only of the types the key may read — MCP tests with a key without each permission.
- [ ] The screen shows type, name and link, a gap has no link, and an empty case says so, in `en` and `es` — LiveView tests; accessibility test AX2 still passes.
- [ ] Reading a case with 100 things of one type does not make one query for each to get their titles — test that counts queries.
- [ ] The payload of `CaseDetached` is frozen and a case stored before this sprint loads — fixture and `mix ddd.check_migrations`.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo looks at the captures of the case screen, desktop and phone, with the six types and with none.

## Riesgos y límites

- What could break: `case-get` and the case screen, which everybody who follows a case reads.
- What must not be touched: the works, gaps and entities that hang; the steps of the case.
- Migrations: no. An earlier release hides the attachments of the new types. It does not filter a `detached` entry of the history, so during a rolling deploy, or after going back, a reader could get the type and id, never the name, of something they do not see.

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
- Start: 2026-12-27T23:12:15+01:00
- Branch: feat/onboarding-and-cases

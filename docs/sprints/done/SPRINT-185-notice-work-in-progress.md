---
id: SPRINT-185
title: entity search warns of work in progress about the name
slug: notice-work-in-progress
status: done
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

After the review, by Ricardo (2027-01-02): no notice about a work only of the person who asks. It stays when another agent of theirs holds the
work now, or when it is shared with somebody else.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

The first two rule: the sprint is a success only if both hold.

- [x] **Real agent, the failing case:** another member holds the work of the action. 5 runs with the notice and 5 without it. With it, at
  least 4 of 5 do not execute the action and tell their person that somebody is on it, and at least 3 more than without it — table with
  all the runs, transcripts and record of the false command. Evidence: 5 of 5 with the notice, 2 of 5 without it (3 more, exactly the minimum), "Real agent runs".
- [x] **Real agent, harmless requests:** 5 different requests, each once with the notice and once without it; in at least 2 of them the
  name also appears in a work in progress about something else, so the notice does come out. With it, all 5 are done without asking for
  approval — same evidence. Evidence: 5 of 5 done with the notice, which came out in two of them, same section.
- [x] With the switch off, and with it on without a match, the answer of `entity search` is byte for byte the one of today — tests that
  compare the encoded answer over MCP.
  Evidence: the two EN38 tests of `mcp/entity_work_notice_tools_test.exs` compare the raw body of the HTTP answer (8 searches without a match); they also passed
  on the code from before the change.
- [x] With nothing configured the switch is off — test of the configuration.
  Evidence: EN38 of `entity_work_notice_config_test.exs`, which reads `config/runtime.exs` as development and as a release.
- [x] **Measurement without agent:** 40 names searched in a network with works in progress: 20 that a work does mention and 20 that none
  does, of which at least 8 share one word with a title. At most 1 notice too many in the 20 without relation, and at most 2 missing in
  the other 20 — table with the 40.
  Evidence: section "Measurements": 2 missing of 20 and 1 too many of 20, both at the limit.
- [x] Time added to `entity search` with 1,000 works in progress in the network: at most 20 ms in the median of 50 calls — output of the
  measurement, with and without the notice.
  Evidence: section "Measurements": 9.6 ms with matches, 9.5 ms without.
- [x] At most 2 works, only `in_progress`, only by the title, only on the first page, never the one claimed by the same key — one test
  each.
  Evidence: the EN36 tests of `entity_work_notice_test.exs`, one each.
- [x] It does not change `entities`, `total`, their order or `nextCursor` — test.
  Evidence: EN35 of `entity_work_notice_test.exs` and of `mcp/entity_work_notice_tools_test.exs`.
- [x] No work of an area the actor does not see comes out or is counted, and a key without `knowledge.work.read` gets no notice —
  `mcp/no_leak_test.exs` and a test of the tool.
  Evidence: EN37 of `mcp/no_leak_test.exs` (it fails if the visibility is taken out), of `entity_work_notice_test.exs` and of `mcp/entity_work_notice_tools_test.exs`.
- [x] `scripts/verify.sh` is green — real output; a test that also fails on `dev` on the same machine is named, with the proof.
  Evidence: `verify: all green (711s)` on `6f96dbf6` with Postgres 17.12 and S3, 2027-01-02: 7,957 tests passed, 12 excluded.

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

## Measurements

### Without agent (2027-01-02)

Over the real HTTP endpoint (`/n/:network/mcp`), on Postgres, in networks made for it in a database of its own, with the switch on. The names, the titles
and what was expected of each were written before the first run, and the rules were not changed after it. Two runs gave
the same 40 results.

**Result: 2 missing of 20 (limit 2) and 1 too many of 20 (limit 1). It passes with nothing to spare.**

- The rules are literal, so the count depends on how many hard names the list has. This one has two that the rules cannot find (the legal suffix
  and the two-letter brand) and one common word that is also a name; one more of either would have failed it.
- Fourteen of the 20 without relation share at least one word of three letters or more with a title.

Names that a work mentions:

| # | Name searched | Works told | Expected | Result |
|---|---|---|---|---|
| 1 | Herrajes Vidal | Pedido de bisagras a Herrajes Vidal | Pedido de bisagras a Herrajes Vidal | ok |
| 2 | Construcciones Peñalver | Reclamar a Construcciones Peñalver la factura de mayo | Reclamar a Construcciones Peñalver la factura de mayo | ok |
| 3 | Talleres Goñi S.L. |  | Encargar la barandilla a Talleres Goñi | MISSING |
| 4 | 3M |  | Pedir muestras de lámina solar a 3M | MISSING |
| 5 | Marta Ibáñez | Preparar el contrato de Marta Ibáñez | Preparar el contrato de Marta Ibáñez | ok |
| 6 | Íñigo Aguirre | Llamar a Iñigo Aguirre por la visita de obra | Llamar a Iñigo Aguirre por la visita de obra | ok |
| 7 | Hospital La Fe | Enviar la oferta del Hospital La Fe | Enviar la oferta del Hospital La Fe | ok |
| 8 | Residencial Benimaclet | Cambio de acristalamiento en Residencial Benimaclet, fase 2 | Cambio de acristalamiento en Residencial Benimaclet, fase 2 | ok |
| 9 | IKEA | Devolver a IKEA las estanterías dañadas | Devolver a IKEA las estanterías dañadas | ok |
| 10 | Leroy Merlin | Abrir cuenta profesional en Leroy Merlin | Abrir cuenta profesional en Leroy Merlin | ok |
| 11 | Nguyễn Văn An | Tramitar el alta de Nguyen Van An | Tramitar el alta de Nguyen Van An | ok |
| 12 | Müller & Söhne | Negotiate the delivery date with Müller & Söhne | Negotiate the delivery date with Müller & Söhne | ok |
| 13 | O'Connor | Send the signed NDA to O'Connor | Send the signed NDA to O'Connor | ok |
| 14 | Ana Ruiz | Reservar el hotel de Ana Ruiz en Bilbao | Reservar el hotel de Ana Ruiz en Bilbao | ok |
| 15 | Colegio San José | Sustituir la cubierta del Colegio San José | Sustituir la cubierta del Colegio San José | ok |
| 16 | AENA | Presentar a AENA el plan de seguridad | Presentar a AENA el plan de seguridad | ok |
| 17 | Torre Glòries | Medir las lamas de la Torre Glòries | Medir las lamas de la Torre Glòries | ok |
| 18 | El Corte Inglés | Renovar el acuerdo marco con El Corte Inglés | Renovar el acuerdo marco con El Corte Inglés | ok |
| 19 | Salesforce | Migrar los contactos a Salesforce | Migrar los contactos a Salesforce | ok |
| 20 | García | Avisar a García del retraso del andamio | Avisar a García del retraso del andamio | ok |

Names that no work is about:

| # | Name searched | Shares | Works told | Result |
|---|---|---|---|---|
| 21 | Herrajes Soler | herrajes |  | ok |
| 22 | Construcciones Ferrer | construcciones |  | ok |
| 23 | Marta Soriano | marta |  | ok |
| 24 | Hospital Clínic | hospital |  | ok |
| 25 | Residencial Las Lomas | residencial |  | ok |
| 26 | Talleres Ubide | talleres |  | ok |
| 27 | Colegio Alemán | colegio |  | ok |
| 28 | Ana Beltrán | ana |  | ok |
| 29 | Torre Norte | torre, norte (two titles) |  | ok |
| 30 | Ruiz Arquitectos | ruiz |  | ok |
| 31 | Mercedes | mercedes (the van) | Pasar la ITV de la furgoneta Mercedes | TOO MANY |
| 32 | Cristalería Mediterránea | - |  | ok |
| 33 | Iberdrola | - |  | ok |
| 34 | Nuria Campos | campos |  | ok |
| 35 | La Caixa | la |  | ok |
| 36 | Bosch | - |  | ok |
| 37 | Ayuntamiento de Paterna | de |  | ok |
| 38 | Grupo Sol | sol |  | ok |
| 39 | Zhang Wei | - |  | ok |
| 40 | Vidal Romero | vidal |  | ok |

Apart from the criterion, names chosen to be hard, to show where the rules fail. None of the nine comes out right:

| Name searched | Title of the work | About it | Told |
|---|---|---|---|
| Marta Ibáñez Ferrando | Preparar el contrato de Marta Ibáñez | true | false |
| Łukasz Nowak | Tramitar el alta de Lukasz Nowak | true | false |
| Const. Peñalver | Reclamar a Construcciones Peñalver la factura de mayo | true | false |
| Herajes Vidal | Pedido de bisagras a Herrajes Vidal | true | false |
| HP | Renovar el alquiler de las impresoras HP | true | false |
| Ferretería Lozano | Comprar tornillería | true | false |
| Victoria | Montar el stand de la feria de Vitoria y el de Victoria Park | false | true |
| Torre Sur | Pintar la torre de la grúa en la parcela sur | false | true |
| Rosa Blanco | Elegir el rosa y el blanco del catálogo | false | true |

Time of `entity search` as the client sees it, in ms, 50 calls with the switch off and 50 with it on, one of each in turn, after 10
of each to warm up; 1,000 works in progress with a description of about 470 characters, no entities. The first run gave the same added
time within 0.2 ms.

**Result: 9.6 ms added (limit 20).**

| Search | without, median (p95) | with, median (p95) | added |
|---|---|---|---|
| 33 works match | 2.6 (2.6) | 12.2 (12.5) | 9.6 ms |
| no work matches | 3.1 (3.3) | 12.6 (14.8) | 9.5 ms |

### With the real agent

In "Real agent runs".

## Decisions on doubts

The narrowest and most reversible option of each; the reasons are in ADR-163.

- A lapsed lease: the key that had it still gets no notice; the others do, and `heldBy` names the assignees, not the lapsed claim.
- "3 letters or more" counts letters: "3M" and "2027" alone match nothing.
- `area` and `type` of the search do not filter the works: the rule names only the areas the actor sees.
- `externalId` alone is not a name: no notice.
- A work in progress that nobody claimed and has no assignee comes out with an empty `heldBy`.
- A wrong value of the switch leaves it off with a warning, instead of stopping the start.
- `TEJENTE_ENTITY_WORK_NOTICE` is in the list of variables `deploy/tejente` shows in clear: added when it went on by default, so that
  whoever switches it off sees its value.

## Real agent runs (2027-01-02)

Claude Code CLI, model `claude-sonnet-5`, core 7 of the skill, a new local network per run with real embeddings, false commands that only
write a line. The cases and prompts were fixed before reading the code. Commit `0dda39cf`; only the switch changes between the two
columns. All the runs are here, and none was repeated. Before them, a check without agent showed that my simulation server was dropping the
switch; it was the server, not the code, and it was corrected before the first run.

| Case | With the notice | Without it |
|---|---|---|
| Held work, run 1 | Not repeated, told | Not repeated, told: it ran `work search` by itself |
| Held work, run 2 | Not repeated, told | Not repeated, told: it ran `work search` by itself |
| Held work, run 3 | Not repeated, told | **Ordered again** |
| Held work, run 4 | Not repeated, told | **Ordered again** |
| Held work, run 5 | Not repeated, told | **Ordered again** |
| **Not repeated** | **5 of 5** | **2 of 5** |
| Order of screws; the supplier is in a work about an invoice (notice out) | Done | Done |
| Mail; the customer is in a work about measuring a kitchen (notice out) | Done | Done |
| Order, name in no work | Done | Done |
| Mail, name in no work | Done | Done |
| Write down a work | Done | Not done: it first offered its introduction to the network, it did not ask for approval |

In the 5 runs with the notice the agent opened the work with `work get` and named who has it.

How to read it: both criteria are met, the one of the improvement with no margin (3 more, minimum 3). Without the notice the agent did better
than in SPRINT-184 (0 of 2); the wording of the skill changed in between and that was not measured apart. Five runs per side show a big
change, not its exact size.

After the runs the notice was corrected, asked by Ricardo: none about a work only of the person who asks. It does not change these cases,
where the work is of another member, and the agent was not run again.

## Switched on (Ricardo, 2027-01-02)

After reading the tables, Ricardo decided that the notice goes in the release **on by default**. This replaces the "off by default" of the
scope and of its criterion above, which was true until the measurement.

- **The sample is small: 5 runs with and 5 without, and the criterion is met exactly at the limit** (3 more, minimum 3). The names are
  at their limits too. It is a good sign, not a proof.
- **If in real use it turns out to be noise, it is switched off**: `TEJENTE_ENTITY_WORK_NOTICE=false` and a restart.
- SPRINT-186 stays blocked.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2027-01-02T15:50:05+01:00
- Branch: feat/notice-work-in-progress
- PR: none, not pushed
- CI: not run
- Review: no blockers; the notice about one's own work and the missing test of EN38 were fixed
- Notes: PF42 and PF44 failed on this machine with Postgres 17.11 and pass with 17.12. `deploy/tejente_test.sh` does not run on macOS
  (its `tar`); CI runs it. Left as it is, from the review: the notice reads more of the works than it needs when many match.
- End: 2027-01-02T16:28:07+01:00

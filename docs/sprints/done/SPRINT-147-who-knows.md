---
id: SPRINT-147
title: "Whom to ask about something, and how to record what is missing: who_knows"
slug: who-knows
status: done
priority: 39
created_at: 2026-12-28
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [search, gaps, members, mcp, no-leak]
---

# SPRINT-147 — Whom to ask about something, and how to record what is missing: who_knows

## Objetivo

"Who knows about building permits in Alicante?" answers "Marta: wrote 4 claims about this, the last in November; and role:licencias, who owns the area". When the network has no answer, the agent also helps its person to leave a good gap: one concrete question, what it is for and who may know. The owner of the area reads all of it.

## Contexto

Proposed by Claude and sent to planning by Ricardo on 2026-12-28. Case `case_62f6f39f-c61e-43e5-8405-20e05d45fb72`, planning work `work_6c597797-620c-46db-adde-e536be3030ba`. Code read at `dev` 231f79a, not run.

- `Search.retrieve/3` finds the claims close to a question among what the actor reads, records nothing, and says `answered`, `weak` or `none`.
- `list_claims` already shows the author of a claim to who reads it.
- `Entities.Application.Nodes.named_in/3` finds the entities a question names; an entity may have a `responsible`, a member.
- `Search.Application.Doors` and `Door` say which discoverable area would have answered, with its owner and nothing else.
- `SimilarGaps.find_similar_gap/5` finds the gap a question would join, among those the actor may meet.
- `report_gap` keeps `context` only in the event of the gap (`GapRegistered`, `GapRepeated`, `GapPromoted`, `GapReopened`). No reader of it was found: the owner never sees it.

Traps:

- The author of a claim extracted from a document is who imported it: they would come out as an expert on everything. `Claim.import` tells them apart.
- `move_claim` creates a candidate whose author is who moves it: moving is not knowing.
- The owner of an area is a role, and may have no holder.
- A gap goes always to the owner of its area, never to a person.
- A handoff needs an anchor that both sides see, and an answer with no visible claim has none but the area.
- A gap is stored whole in `data`, and an earlier release cannot load a field it does not know.
- `search` registers a predicted gap by itself when the outcome is `none`, not when it is `weak`.
- `context` has never been checked against the forbidden data of an area.

Previous decisions to respect: ADR-008, ADR-029 and ADR-036 (gaps), ADR-038 (who decides them), ADR-044 (names and e-mails), ADR-046 (handoffs), ADR-068 (doors), ADR-071 (no leak), ADR-096, and one intention per tool.

## Alcance

### Dentro

- **Tool `who_knows`**, read only: `question` (a topic or a question) and, optionally, `areas`. It needs the permissions to read claims and members. It costs one embedding, as `search`, and calls no model.
- **Who comes out**, at most 5, with these reasons and in this order:
  1. the `responsible` of an entity the question names;
  2. the authors of the claims close to the question, the most recent first;
  3. the owner role of the area of the closest claims, with who holds it, or saying that nobody does.
- **Each one** carries name, actor id or role, and its reasons: how many claims, up to 3 of their ids and the date of the last one. Somebody with two reasons comes once, with both. No score and no e-mail.
- **What counts**: claims active, in doubt, disputed or expired, that the caller reads and that come close enough in meaning. Not the imported ones, nor having approved or moved one.
- **Who is left out**: who is no longer a member, who does not read those claims today, and the caller, told apart as "you wrote some of this". A claim an agent wrote counts for its person.
- **Nobody clear**: it says so and gives the owner of the closest area, if any. For a door, only its owner, as `search` does.
- **How to ask**: for a person, a `handoff` ready to send, anchored to a claim both see; for the owner, the gap.
- **When the network has no answer** (`weak` or `none`), a block about the gap:
  - the similar gap that exists and the caller may meet, with how many asked, so that they join it;
  - else a `report_gap` ready to send: question, area, its owner and who may know;
  - and what to settle with the person first: one concrete question, and what it is for. A topic with no question is not given as ready.
- **When it has one**, no gap: it names the claims that answer.
- **It writes nothing**: no gap, no usage entry that predicts one, no notice.
- **`report_gap` takes `mayKnow`**: up to 3 actor ids, members of the network. It goes in the event of the gap, beside `context`. Nobody is told that they were named.
- **The owner reads both**: `explore` in mode `to_review` adds to each gap the last 5 contexts and who may know, only for who may decide it, without saying who asked. A context with data the area does not keep is left out, saying so. Those written before this sprint are read too.
- The guidance of `search`, when it does not answer, names `who_knows`. `help` and hints of the three tools, and `calls/1` of the no-leak battery. `docs/SPEC.md` (new R-ids; the ones of gaps amended), its index, and the next free ADR.

### Fuera

- Profiles of skills, scores and rankings of people. The help says that it is not for judging anybody.
- Asking not to appear.
- Sending the handoff or registering the gap by itself.
- A gap addressed to a person.
- The web: neither `who_knows` nor the context of a gap.
- Documents, works and cases as a sign that somebody knows.

## Plan de implementación

Tests first in each step.

1. Who knows, pure: from claims, entities, areas and members to a list with reasons and order.
2. The use case, over `retrieve/3`, the entities and the doors, with who is left out.
3. The block about the gap: the similar one, or the one to send.
4. `mayKnow` in `report_gap`, and both data in the review, reading the events of the gaps of a page in one query.
5. The tool, help, hints, guidance of `search`, the no-leak calls and the docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat): accepted the recommendations about a tool of its own, what counts, the order, who is left out, no way to ask not to appear, and what to say when nobody is clear. He asked for the tool to help also to record new gaps, and accepted how: it shows the similar gap or prepares one, the person confirms, `report_gap` registers it with who may know, and the owner reads that and the context from their agent.
- Settled while planning, not asked:
  - The context and who may know are read from the events: the stored gap does not change and no migration is needed.
  - The owner is not told who wrote each context, as today they see only how many asked and with which roles.
  - A context with forbidden data is hidden on reading and not refused on writing: a refusal would tell the rules of an area that is only a door.
  - The name comes as in `member list`; with no permission to read members the call is refused naming it.
  - It merges without a person's review: there is no screen to look at.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With claims of two authors, both come and the owner after, each with number, ids and date that match what was written — use case test.
- [x] Who only imported the document, approved or moved a claim does not come as an author — tests.
- [x] The responsible of a named entity comes first; with claims too, once with both reasons — test.
- [x] A former member, somebody who no longer reads the area and the caller are not among the people; a claim of an agent counts for its person — tests.
- [x] A question far from everything says that nobody is clear and invents no one; an owner role with no holder is said — tests.
- [x] With a door, only its owner comes, with no person, number or date — test.
- [x] The handoff it prepares is accepted by `handoff send` as it is, and the gap by `report_gap` — MCP tests.
- [x] With no answer and a similar gap, it is shown with how many asked; without one, a gap is prepared; with an answer, neither — tests.
- [x] A bare topic is not given as a gap ready to send, and the answer says what to settle — test.
- [x] After any call there are no new gaps, events, notices or usage entries that predict a gap — test.
- [x] `mayKnow` refuses a non member and a fourth person; two people that report the same gap with different names keep both — tests.
- [x] Who may decide the gap reads the contexts and who may know; who only reads the area does not; none says who asked — tests over the whole answer.
- [x] A context with data the area does not keep is left out, saying so, also one written before — test.
- [x] Two networks that differ only in what the actor cannot read give the same answer — the no-leak battery, with the new calls.
- [x] No e-mail comes, with the setting of the network on or off — test.
- [x] The number of queries of a page of the review does not grow with its gaps — Postgres test.
- [x] No language model is called — test.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: tests that pin the list of tools, the guidance of `search` and what `explore to_review` answers.
- What must not be touched: what `search` finds and when it registers a gap, and who decides one.
- It tells who wrote, not who knows most: somebody who knows and never wrote does not come out.
- In a small network it may often name the same person.
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: No blocker. Lesser findings fixed in f6259fb and ab83be3. The reviewer also looked at the ten sprints together and found nothing between them. All tests run with --stale
- Merge (commit): none
- Notes / blockers: Limits in ADR-139: hidden claims in a readable area take rows of the 200 looked at, as in search; a member named as the id of another gets no prepared handoff; the hourly limit of handoffs is not foreseen. Not run: S3, outbox_e2e, full suites, CI
- Start: 2026-12-28T23:05:40+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T23:57:35+01:00

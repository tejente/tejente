---
id: SPRINT-086
title: Citations with their page on the claim
slug: citations-with-page-on-the-claim
status: done
priority: 43
created_at: 2026-12-21
depends_on: [SPRINT-085]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [ingest, evidence, web]
---

# SPRINT-086 — Citations with their page on the claim

## Objetivo

Whoever opens a claim taken from a document sees its citations, like "manual.pdf, version 2, page 12", with the literal text and the download; a rule repeated in a document is one proposal with several citations.

## Contexto

- Case `case_371f8a3a-6dcb-4571-99d2-2ac88d53e82c`, planning work `work_9ffde7e0-bff4-4f20-a19b-8f2c1f7c33db` (agreed design).
- Code read at `dev` 12da4bf. Read what earlier sprints merged before touching shared files.
- SPRINT-084 keeps the page and the excerpt of each link; SPRINT-085 reads PDFs.
- `classify/7` compares only with active claims, so a rule on three pages gives three proposals. The vector of a proposal waiting for review is not in the index.
- The web shows no evidence of a claim today; `Evidence.for_claim/3` already filters what the actor may read.

## Alcance

### Dentro

- Within an import, a claim that says practically the same as an earlier proposal of that import, for the same area, is not proposed again: its fragments and excerpt are added to the first one.
- "The same" is the present rule for duplicates: `duplicate_threshold` and `Facts.same?/2`. Another figure or negation keeps them apart.
- The result of the import says how many were joined.
- Claim page: a section with its citations, each with document, version, page or pages, excerpt and download of that version.
- The reviewer sees the same citations of a proposal, wherever the page of the claim serves it.
- Texts with gettext, spec, ADR note and `help`.

### Fuera

- Opening the PDF inside the web at its page: it needs its own security review.
- Joining claims of different imports or adding citations to claims that existed before.
- Citations of claims proposed by hand or `pre_extracted`.

## Plan de implementación

1. Tests of the joining, see them fail; then the comparison in `RunImports`.
2. The count, in the job, `list_imports` and the notice.
3. The section on the claim page.
4. Docs.

## Decisiones ya tomadas

User, 2026-12-21:
- Join only what says practically the same, with the present criterion; with another figure or negation they stay apart for the reviewer.
- The web shows the page and the download; it does not open the PDF inside.

Settled while planning:
- The vectors of the proposals of the import are kept in memory while it runs and calculated again when it resumes; nothing new is stored.
- A proposal approved while the import runs still receives citations; a rejected one does not, and the claim is then proposed apart.
- It applies to every imported document, not only PDFs. Without a page, the citation shows document and version.
- Consecutive pages of one excerpt are shown together ("pages 4-5").

User:
- 2026-12-21, later: merge automatically when CI is green (it replaces the review by a person before the merge).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The same rule on pages 1, 3 and 7 gives one proposal with three citations — test.
  - `ingest_repeats_test.exs`: "IN21 the same rule on pages 1, 3 and 7 gives one proposal with three citations".
- [x] "30 days" and "60 days", and a sentence and its negation, stay as two proposals — test.
  - `ingest_repeats_test.exs`: "IN21 another figure keeps two proposals" and "IN21 a sentence and its negation stay two proposals".
- [x] An import interrupted between two repetitions resumes and still joins them — test.
  - `ingest_repeats_test.exs`: "IN21 an import interrupted between two repetitions resumes and still joins them" and "IN21 a segment run again adds no citation twice and counts no join twice"; with another answer on the rerun: "IN21 in another order, each rule keeps its own proposal", "IN21 with another first claim, the new one is dropped there and never joined to the old one", "IN21 with fewer claims, what was proposed still takes its repetitions" and "IN21 with more claims, each is proposed once".
- [x] The result says how many were joined — test of `list_imports`.
  - `ingest_repeats_test.exs`: "IN22 is in list_imports and in the notice of whoever sent the document".
- [x] The claim page shows document, version, page, excerpt and a download that works — LiveView test.
  - `citations_live_test.exs`: "EV16 the claim page shows document, version, page and excerpt of each citation" and "EV16 the download gives the bytes of that version".
- [x] Whoever sees the claim but not the document sees no citation and no hint that there is one — LiveView test and `no_leak_test.exs`.
  - `citations_live_test.exs`: "EV17 who sees the claim but not the document sees no citation and no hint of one"; over MCP, `mcp/citations_no_leak_test.exs`: "EV17 the joined count and the citations say nothing to who cannot read the document" (a file of its own, because PR 34 splits `no_leak_test.exs`, which this sprint does not change). Each filter (list_imports, the owners' notice, the evidence) was broken once and the test failed.
- [x] The section reads well on desktop and mobile — screenshots in the PR, for the user to look at.
  - Screenshots at 1280 and 375 px taken and checked by the executor (claim page, cut and whole excerpt, review screen); also looked at by the orchestrator. Sent to the user in the session on 2026-12-22 instead of attached to the PR; the opinion of the user is pending and does not hold the merge.

## Verificación

Inside `tejente/` with the test database reachable (`mix deps.get` first):

```bash
scripts/verify.sh
```

## Riesgos y límites

- Joining too much would hide a rule: the figures and negations check is what prevents it, and it is not relaxed.
- What must not be touched under any circumstances: the headers of custody downloads.
- Migrations, schema or public API changes: none; a new count in the import result.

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
- Start: 2026-12-22T15:00:37+01:00
- Branch: sprint/sprint-086-citations-with-page-on-the-claim

### Executor notes: choices taken where the sprint did not say

- Citations are shown only for claims taken from a document (origin ingest). Claims proposed by hand or `pre_extracted` show no section; a link kept before SPRINT-084 shows document, version and page without excerpt.
- `pre_extracted` imports are not joined: each claim was sent on purpose, with its own links.
- After an approved change, the claim shows the citations of the document its present text comes from.
- The joined count is in the job, `list_imports` (hidden from who cannot read the document) and the sender's notice; not in the area owners' notice nor in the event payload, so no frozen fixture changes. The key is absent when nothing was joined, and in older jobs.
- A repetition whose excerpt has data the area forbids is not added to the first proposal.
- Known limit: the model may return a repeated rule only once per call; it is then cited at its first place (EV12).
- Fix round 1 (review of PR 35): the state of the first proposal is decided when the citation is written ("IN21 rejected during the phrasings/links...", "IN21 archived during the phrasings...", "IN21 an absorbed change ..."); a rerun matches stored claims by text; a candidate with another text in the place of a stored claim is still not proposed, as before the sprint (EV12), and is now counted as dropped; two-page excerpts show both pages ("EV16 a two-page excerpt keeps both pages..."); each citation control has its own accessible name (`screens_accessibility_test.exs`, "AX2 a ficha and a proposal with citations"); measured cost in ADR-101.
- Fix round 2: a rerun with rephrased claims counted them as repetitions. A candidate that repeats a claim this segment had proposed and no candidate has taken is now that claim ("IN21 rerun all rephrased...", "...rephrased in another order", "IN21 a third run gives the same counts", "IN21 the identical text is the replay...", "IN21 rephrased, and said again by a later segment..."; the invariant over 300 generated imports in "IN21 proposed is what the job holds..."). A stored claim the new answer no longer says is still counted as proposed (narrowest reading of "proposed is the number of claims of the job"). Citations: readability is decided once per document and area by `Evidence.visible`, and neighbours are loaded in one call; for 40 two-page citations of one document `areas.get` 8,251 to 6, `documents.get` 1,651 to 2, `fragments.get_many` 80 to 1 ("EV16 the store calls do not grow..."). The sender's notice without the joined count has its test ("IN22 is not in the notice of a sender...").
- PR: https://github.com/tejente/tejente/pull/35
- End: 2026-12-22T16:43:14+01:00

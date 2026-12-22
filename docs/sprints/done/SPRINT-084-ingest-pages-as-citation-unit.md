---
id: SPRINT-084
title: "Ingest: the page is the unit of citation"
slug: ingest-pages-as-citation-unit
status: done
priority: 45
created_at: 2026-12-21
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [ingest, evidence]
---

# SPRINT-084 — Ingest: the page is the unit of citation

## Objetivo

A document whose reader gives pages is ingested page by page: every fragment knows its page, and every claim links to the page or pages its literal excerpt is on.

## Contexto

- Case `case_371f8a3a-6dcb-4571-99d2-2ac88d53e82c`, planning work `work_9ffde7e0-bff4-4f20-a19b-8f2c1f7c33db` (agreed design).
- Code read at `dev` 12da4bf. Read what earlier sprints merged before touching shared files.
- First of three: SPRINT-085 reads PDFs, SPRINT-086 shows the citations. No reader gives pages yet, so this one is tested with a double.
- `DocumentReader` already allows `page` in a section, but `RunImports.push/3` drops it and `Fragment` has no field for it.
- Today a segment (up to `segment_chars`, 4000) is one model call and one fragment, and `link_evidence/4` links a claim to the fragment at the position of its segment, wherever the excerpt is.
- ADR-015, ADR-026, ADR-028; EV1 to EV9 and IN1 in `docs/SPEC.md`.

## Alcance

### Dentro

- With pages, a fragment never spans two of them; a page longer than `segment_chars` gives several fragments with the same page.
- One model call still reads up to `segment_chars`: short consecutive pages travel together, and each keeps its number.
- With pages, the call also carries the last title, the end of the previous segment and the start of the next one, marked as context only.
- The excerpt is looked for in the text of the segment, or starting in it and ending in the next one. The claim links to every fragment the excerpt covers.
- The link keeps the literal excerpt.
- `get_claim` with `includeEvidence` and the `evidence` of `search` give `page` when there is one.
- Expand migration: nullable `document_fragments.page` and `claim_fragments.excerpt`.
- Spec (EV2 and EV5 amended, next free ids for the rest), the next free ADR and the glossary.

### Fuera

- Reading PDFs (SPRINT-085); joining repeated claims and the web (SPRINT-086).
- Any change in how text and Markdown are cut, linked or sent to the model.
- Filling the page of fragments that already exist.

## Plan de implementación

1. Migration, `Fragment`, both fragment stores and their contract test.
2. A segment holds its parts (`page`, `text`); a job saved without parts is read as a single part.
3. `IndexFragments` makes one fragment per part, in order.
4. Context in `ExtractClaims`, only when the input has it.
5. Find the fragments of an excerpt and link them.
6. `Evidence.present/2`, MCP output, `no_leak_world.ex`, docs.

## Decisiones ya tomadas

User, 2026-12-21:
- The page is the unit of citation, and the model reads it with the context of its neighbours.
- The original stays whole in custody: the text is divided, not the file.
- An excerpt across two pages cites both. Short pages share a call.
- The number is the position of the page in the file, not the printed one.

Settled while planning:
- Context is about 500 characters on each side, cut at a word.
- An excerpt that starts in the previous context is dropped: it belongs to the previous segment.
- An excerpt found more than once in a segment links to its first place.
- The comparison ignores case and white space, as `normalize/1` does today.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Three short pages read in one call give three fragments with pages 1, 2 and 3 — test with a reader double.
- [ ] A claim whose excerpt is on page 2 links only to the fragment of page 2 — test.
- [ ] An excerpt from the end of page 4 to the start of page 5 links to both, in the same segment and in two — two tests.
- [ ] An excerpt found only in the previous context is dropped and counted — test.
- [ ] Text and Markdown give the same segments, fragment ids and prompts as before — existing tests, and the present cases of `prompts.json` unchanged byte for byte.
- [ ] A job saved before this change, half done, resumes and finishes — test.
- [ ] `get_claim` and `search` give `page` when there is one and omit it when there is not — MCP tests.
- [ ] Both fragment stores pass the same contract with `page` and `excerpt` — contract test.
- [ ] `mix ddd.check_migrations` passes — command output.

## Verificación

Inside `tejente/` with the test database reachable (`mix deps.get` first):

```bash
scripts/verify.sh
```

## Riesgos y límites

- More fragments in a document with pages means more embeddings; model calls stay about the same.
- A paragraph moved to another page by a new version is embedded again. Accepted.
- What must not be touched under any circumstances: the limits of `segment_chars` and the ids of existing fragments.
- Migrations: yes, two nullable columns. Reverting the code leaves them unused.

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
- Start: 2026-12-22T02:48:48+01:00
- Branch: sprint/sprint-084-ingest-pages-as-citation-unit

## Executor notes

- A segment of a document with pages keeps `title` and `text` as before and adds `parts`; only that shape triggers the new behaviour, so text and Markdown jobs are stored exactly as before.
- A part with its own title, other than the segment's, starts a new segment. "Last title" is sent only when the segment has none.
- With pages, a long paragraph is cut between words (text and Markdown keep the old grapheme cut), so an excerpt that runs from one piece into the next is still found.
- A segment run again links by the excerpt the proposal keeps, not by the new answer of the model, so a claim never cites a page its excerpt is not on.
- `pre_extracted` links keep no excerpt: they were not taken from a segment of the import. They are not made to a fragment that has a page (review, round 1: `get_claim` cited page 1 wherever the excerpt was). Without pages the link to the fragment at position 0 is unchanged, so SPRINT-086, which leaves `pre_extracted` citations out of its scope, will still find that link there: it has no excerpt.
- `claim_fragments` moved from `:unlinked` to `:purged` in the purge inventory: its rows are removed and now carry document text.
- For SPRINT-086: `FragmentStore.excerpts/2` gives the excerpt of each link of a claim; `Fragment.page` gives its page. A second link of the same claim and fragment keeps the first excerpt.
- PR: https://github.com/tejente/tejente/pull/31
- End: 2026-12-22T03:21:39+01:00

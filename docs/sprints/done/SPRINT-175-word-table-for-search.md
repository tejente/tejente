---
id: SPRINT-175
title: The search by words reads a table of words
slug: word-table-for-search
status: done
priority: 30
created_at: 2026-12-30
depends_on: [SPRINT-164]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [performance, database, migrations, search]
---

# SPRINT-175 — The search by words reads a table of words

## Objetivo

In a large network a question is searched by words through an index, with the same answers as today and without loosening row level security.

## Contexto

Option 2 of ADR-147. Under row level security `@@` is not leakproof, so the search reads the rows of the table and never enters the GIN index; equality of text is leakproof. Read `docs/PERFORMANCE.md` ("Row level security and the indexes") and `search/infrastructure/ecto_lexical_index.ex` first.

Measured on 2026-12-30 with a prototype in SQL that was not kept. 113 000 invented texts of 8 to 40 words (22 different ones each), words spread as in a language (frequency 1/rank), one network with 100 000; as `tejente_app`, no parallel workers, PostgreSQL 17.11 on a Mac. Medians of 5, in ms, in the network of 100 000:

| Search | Today | Words, key only | Words, covering index | Today's table read once |
|---|---|---|---|---|
| question of 8 words, 5 common | 656 | 139 | 52 | 358 |
| 20 words | 1 154 | 242 | 80 | 498 |
| 3 content words | 130 | 0.4 | 0.4 | 37 |

- In a network of 10 000 texts the first goes from 72 to 4 (covering); in one of 1 000, from 6 to 0.5.
- The answers were the same in 60 random questions, with and without areas and phrasings, in three networks.
- Size: 2.5 million rows; 201 MB and 116 MB of indexes with the key only, 202 MB of indexes with the covering one. `lexical_index` is 103 MB.
- A write of a text went from 0.05 to 0.4 ms, and from 1.6 to 26 KB of WAL, with a trigger and the key only.
- Filling it and making its indexes took about 7 s, in one statement.
- Not measured: `explore`, many sessions at once, real texts, the server.

## Alcance

### Dentro

- Table `knowledge.lexical_words`: a row for each different lexeme of each row of `lexical_index` (network, word, `seq` of the row, claim, area, kind, origin), under row level security, enabled and forced, with the policy `tenant`.
- A unique index by (network, word, `seq`) that includes what the search filters by and returns, so it is an index only scan; and one by (network, `seq`) for the deletes.
- A trigger of `lexical_index` keeps it on insert, update and delete, whatever release writes. The words are the lexemes of `tsv`, not another split of the text. A change of only the area, or of none of its columns, does not write the words again if the measurement shows that it is worth it.
- A migration fills the old rows in batches, as `20270124100000_query_columns_fill` does (networks, lock limit, retries): no command after the deploy. Each batch locks its rows of `lexical_index`, so that a write of the previous release at the same time leaves no old word. It ends by looking for rows without words. ~~It fails if one is left.~~ Changed during the sprint: it lists them in `lexical_words_pending` and the search reads those from `lexical_index` (see the decisions).
- `search/4` and `search_each/4` of `EctoLexicalIndex` read the new table. Each word of a question becomes the lexemes that `plainto_tsquery('simple', word)` asks for, and counts when the row has them all, as today.
- The table is added where the tenant tables are listed: `tenant_guard.ex`, `test/support/postgres.ex` and what else names `work_claims`.
- Measure with `scripts/bench_queries.sh` before and after, also `explore answerable` and `for_me`, and look again at how many questions share a statement (`@at_once`). The results go to `docs/PERFORMANCE.md`.
- ADR-147 becomes Accepted with option 2 and these numbers; R-ids PF42 and next in `docs/SPEC.md` and `SPEC_INDEX.md`.

### Fuera

- Options 3 and 4 of ADR-147: partitions, `SECURITY DEFINER` functions or leakproof marks.
- Removing the GIN index or the column `tsv`: in a later release, once no release reads them.
- Changing the score, leaving out common words, or searching by root or with typing errors.
- The search by meaning.

## Plan de implementación

Tests first in each step.

1. Run the bench on `dev`: the baseline.
2. Tests that compare the new search with the present query, which is kept in the test support as the reference; see them fail.
3. Table, trigger and indexes; the fill; then the adapter.
4. Run the bench again; write the results, the ADR and the requirements.

## Decisiones ya tomadas

- Ricardo, 2026-12-30: option 2, after seeing the evaluation above.
- Ricardo, 2026-12-30: a deploy needs no command after it: old rows are filled by a migration.
- Ricardo, 2026-12-30: the time of the tests must not keep growing. What only proves that this change alters no answer is tagged and left out of the default run, as `saved_answers` is.
- Ricardo, 2026-12-30, during the sprint: the name (id) of a new area has at most 200 characters. It goes in its own commit; it closes the only case found in which a text could not be written.
- Ricardo, 2026-12-30, during the sprint: a text that cannot be filled must not stop a deploy. With `tejente update` the release before is already stopped, so a failed migration leaves the instance without service.
- Settled while planning, not asked: the covering index, for its reading time, at the cost of some 90 MB more in the large network.
- Settled while planning, not asked: `auto_merge: false`, as the other sprints that change tables of production.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The same claims, scores and order as the present query for at least 200 random questions, with and without areas, kinds and origins, in several networks — a comparison test left out of the default run, and a short one in it. **Evidence:** `LexicalWordsTest`: 400 random questions in three networks (`saved_answers`) and a short one by default; the reviewer ran 1500 more rounds, no difference.
- [x] Words with accents, numbers, `1e5`, repeated words, a question with no word and a word that is in every text give the same as the present query — test. **Evidence:** `PF43 accents, numbers, …`, now also with `1e5n`, which gives two lexemes.
- [x] The plan of the search, as `tejente_app` in the large network, is an index only scan of the new index — report of the bench. **Evidence:** after report: `lexical_words_pkey`, index only scan, 0 heap fetches.
- [x] The question of the bench by words takes at most a quarter of the time of the baseline, in the same machine — the two reports, with the times of `explore answerable` and `for_me` before and after. **Evidence:** 775 to 98 ms (1/7.9); `explore answerable` 10 151 to 4 264 ms, `for_me` 12 592 to 6 626 ms.
- [x] After adding, changing, moving to another area and removing a text or its phrasings, the words are exactly those of `lexical_index` — test. Nothing of an erased text is left in the table. **Evidence:** `PF42 …` and the purge test EN21.
- [x] The fill works as a role that row level security holds back, with one connection, stopped and run again, and with the previous release writing at the same time — migration test. **Evidence:** `PF44 …`; the reviewer filled 100 000 rows with three clients writing: none missing, none left over.
- [x] A lexeme of the longest size that `tsvector` keeps (2 047 bytes), with long area and claim names, can be written: the entry of the index stays under the limit of a btree — test. **Evidence:** `PF42 …` with area and claim names of 200 bytes; new area ids are limited to 200 characters.
- [x] A network reads no word of another; the no-leak battery (ADR-071) passes unchanged. **Evidence:** `PF43 as the app role…`; `no_leak_test.exs` unchanged and green.
- [x] `MIX_ENV=test mix ddd.check_migrations` passes, and the migrations roll back and apply again. **Evidence:** "no issues"; both rolled back and applied again on the final code.
- [x] The new tests add at most 10 s to the default run — `--slowest-modules`, before and after. **Evidence:** some 7 s; the test of the long waits of the migration (5 s) is tagged `timing`, out of the default run.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
scripts/bench_queries.sh
```

- The bench needs a Docker engine that is already running; it is not started or stopped for it.
- Every test creates its own network. No paid AI call.

## Riesgos y límites

- What could break: the search of every question. A row without its words is found only if it is in `lexical_words_pending`, where the fill writes the ones it leaves.
- Cost: about 22 rows and 24 KB more of WAL for each text; an import of many texts writes more. If the bench shows an import more than twice as slow, stop and tell the user.
- An index only scan needs the table vacuumed: after many writes it reads the table too. Measure it also before a vacuum.
- What must not be touched: applied migrations, the policies and roles that exist, the function `tejente_words`.
- Migrations: yes, only expand; the previous release keeps searching in `lexical_index`. Public API: no change.
- Rollback: go back to the previous release; the table and its trigger may stay.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-30T11:14:50+01:00
- Branch: perf/word-table
- Worktree: tejente-word-table (local chain, a database of its own on port 5437)
- Executor agent: sprint-executor (Sonnet), one round of fixes
- PR: from the branch `perf/word-table`
- CI: in the pull request
- Review: sprint-reviewer (Opus), clean context, twice (the sprint, and the change of the fill): no blockers; its findings are fixed
- Checks on the final branch: knowledge 3824 passed. Before the last fix, which touches only the fill: networks 327, web 1520 + 1131, accounts 250, event bus 38, shared 26, all passed. Format, compile with warnings as errors, credo, gettext, boundaries and `ddd.check_migrations` clean; both migrations rolled back and applied again. Screens of the area editor looked at in es and en and at a phone width.
- Bench of the final search: 94 ms for one question (775 before), `explore answerable` 3 866 ms, `for_me` 7 255 ms.
- `IsolationTest` TN7 failed once by time (406 ms, limit 350) with the machine loaded; it passed alone and in the last run.
- Not run: a stress test of several writers during the fill with the list of pending texts; `scripts/verify.sh` as a whole (its parts were), S3 tests, `outbox_e2e` and real calls to AI.
- Notes: `mix test --only saved_answers` gives other answers for PF18 and PF27 with pgvector 1.0.0 than with 0.8.6: only the order of equal scores of the search by meaning, before and after this sprint.
- End: 2026-12-30T12:52:46+01:00

---
id: SPRINT-175
title: The search by words reads a table of words
slug: word-table-for-search
status: running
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
- A migration fills the old rows in batches, as `20270124100000_query_columns_fill` does (networks, lock limit, retries): no command after the deploy. Each batch locks its rows of `lexical_index`, so that a write of the previous release at the same time leaves no old word. It ends by checking that no row is missing, and fails if one is.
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
- Settled while planning, not asked: the covering index, for its reading time, at the cost of some 90 MB more in the large network.
- Settled while planning, not asked: `auto_merge: false`, as the other sprints that change tables of production.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The same claims, scores and order as the present query for at least 200 random questions, with and without areas, kinds and origins, in several networks — a comparison test left out of the default run, and a short one in it.
- [ ] Words with accents, numbers, `1e5`, repeated words, a question with no word and a word that is in every text give the same as the present query — test.
- [ ] The plan of the search, as `tejente_app` in the large network, is an index only scan of the new index — report of the bench.
- [ ] The question of the bench by words takes at most a quarter of the time of the baseline, in the same machine — the two reports, with the times of `explore answerable` and `for_me` before and after.
- [ ] After adding, changing, moving to another area and removing a text or its phrasings, the words are exactly those of `lexical_index` — test. Nothing of an erased text is left in the table.
- [ ] The fill works as a role that row level security holds back, with one connection, stopped and run again, and with the previous release writing at the same time — migration test.
- [ ] A lexeme of the longest size that `tsvector` keeps (2 047 bytes), with long area and claim names, can be written: the entry of the index stays under the limit of a btree — test.
- [ ] A network reads no word of another; the no-leak battery (ADR-071) passes unchanged.
- [ ] `MIX_ENV=test mix ddd.check_migrations` passes, and the migrations roll back and apply again.
- [ ] The new tests add at most 10 s to the default run — `--slowest-modules`, before and after.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
scripts/bench_queries.sh
```

- The bench needs a Docker engine that is already running; it is not started or stopped for it.
- Every test creates its own network. No paid AI call.

## Riesgos y límites

- What could break: the search of every question. A row without its words is not found, so the new release only starts once the fill has checked that none is missing.
- Cost: about 22 rows and 24 KB more of WAL for each text; an import of many texts writes more. If the bench shows an import more than twice as slow, stop and tell the user.
- An index only scan needs the table vacuumed: after many writes it reads the table too. Measure it also before a vacuum.
- What must not be touched: applied migrations, the policies and roles that exist, the function `tejente_words`.
- Migrations: yes, only expand; the previous release keeps searching in `lexical_index`. Public API: no change.
- Rollback: go back to the previous release; the table and its trigger may stay.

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
- Start: 2026-12-30T11:14:50+01:00
- Branch: perf/word-table

# Performance: queries per operation

What each important operation asks PostgreSQL, and what a network where nothing happens costs. Measured on the
product code of commit `7dc2882` (SPRINT-155, 2026-12-29); the idle round, the configuration of one request and
the round of the trays again with SPRINT-158, `search` and `get_claim` with SPRINT-160, the review,
`list_pending`, `skill list`, `explore` and `pending` with SPRINT-161, `list_claims` with SPRINT-162, and the
lists of documents, works, cases and pointers with SPRINT-163. The statements of the operations that share a
transaction are those of SPRINT-164. No time is measured here: counts do not depend on
the machine. Times and query plans of a large network are at the end, in [Plans at volume](#plans-at-volume).

## How to read the numbers

- **Reads**: statements that read a table (a `SELECT` or `WITH` with a `FROM`).
- **Statements**: everything sent. A read on its own is about five statements (`begin`, the network and the
  role, the query, their reset and `commit`; `shared/infrastructure/sql.ex`). Reads that share a transaction
  send four statements around all of them ([Since SPRINT-164](#since-sprint-164)).
- **2 / 12**: the same operation in a network with 2 and with 12 areas, with one of each thing it lists in
  every area (three claims: one active, one disputed, one suspect).
- **Listed**: how many of what it lists came back, so that a row that stays flat did list more. Some stop at a
  limit of the operation (20 in `explore` and `list_pending`, 5 pieces of evidence), so they are not six times more.
- The counts are exact. The table is `@table` in
  `apps/tejente_web/test/tejente_web/query_counts_test.exs`: it fails when a number changes, up or down, and
  says which query repeats. An operation that grows carries the sprint that fixes it; whoever fixes it writes
  the new numbers there and here and takes the mark off.

Run it from the umbrella root:

    MIX_ENV=test mix test apps/tejente_web/test/tejente_web/query_counts_test.exs

The operations are in `apps/tejente_web/test/support/operations.ex`, apart from their numbers, and run on any
network through an MCP session. The counter is `Tejente.Knowledge.Test.QueryCount`: it counts, for the repos of
knowledge, networks and accounts, the queries of the calling process and of the tasks it starts (by their
`$callers`; a tick of a scheduled process runs each network in one).

## What is not in a number

- The API key and the membership of the request, and the load of the configuration (its own row), which every
  request pays before its tool.
- No language model, judge or vault of production: the test adapters. `explore answerable` reads the question
  of each claim from the cache, written by the test.
- Writes of the product (`propose`, `decide`, …) are not measured.
- The pollers of the outbox and the tickers of the networks context (`ExpiryTicker`, `NetworkExpiryTicker`) are
  not in the idle minute.

## Operations

| Operation | Listed 2 / 12 | Reads 2 / 12 | Statements 2 / 12 | Grows, fixed by |
|---|---|---|---|---|
| `search` | 6 / 36 | 16 / 16 | 42 / 42 | no |
| `search` answered by documents only (evidence) | 2 / 5 | 23 / 23 | 66 / 66 | no |
| `explore answerable` | 2 / 12 | 8 / 9 | 41 / 46 | bounded (word searches, 6 to a statement) |
| `explore popular` | 6 / 20 | 3 / 3 | 15 / 15 | no |
| `explore likely_gaps` | 3 / 13 | 12 / 12 | 63 / 63 | no |
| `explore for_me` | 10 / 20 | 15 / 16 | 77 / 82 | bounded (the same) |
| `review_queue` (`explore to_review`) | 2 / 12 | 19 / 19 | 40 / 40 | no |
| `get_claim` | 2 / 12 | 12 / 12 | 60 / 60 | no |
| `list_claims` | 2 / 12 | 3 / 3 | 7 / 7 | no |
| `list_pending` | 9 / 20 | 14 / 13 | 19 / 18 | no |
| `list_pending` with `count_only` | 9 / 49 | 7 / 7 | 11 / 11 | no |
| `skill list` | 2 / 12 | 6 / 6 | 10 / 10 | no |
| `custody list` (documents) | 8 / 48 | 3 / 3 | 7 / 7 | no |
| `work search` | 4 / 24 | 6 / 6 | 10 / 10 | no |
| `workflow case-search` | 2 / 12 | 5 / 5 | 9 / 9 | no |
| `pointer search` | 2 / 12 | 4 / 4 | 8 / 8 | no |
| `entity search` | 3 / 13 | 2 / 2 | 6 / 6 | no |
| `whoami` | 17 / 97 pending | 23 / 33 | 91 / 141 | no sprint yet |
| configuration of one request | | 7 / 7 | 11 / 11 | no |
| `pending` without a tray | 17 / 97 | 30 / 50 | 44 / 64 | no sprint yet |
| `pending` from its tray | 17 / 97 | 20 / 30 | 24 / 34 | no sprint yet |
| one round of the trays after a change | | 18 / 18 | 47 / 47 | no |

"No" means the number of queries does not grow, not that the operation is cheap: `entity search` loads every
entity of the areas in one query and cuts after (left so, [Since SPRINT-163](#since-sprint-163)), and the other
lists read a light row of every item that passes their filters ([Since SPRINT-162](#since-sprint-162),
[Since SPRINT-163](#since-sprint-163)).

### What repeats, and what a mark does not cover

Read from the failures' list of repeated queries, for whoever takes each mark off.

- `pending`: the claims that handoffs are anchored on, one by one, and nothing else.
- `whoami`: one read for each handoff anchored on a claim (PF5 leaves the anchors other than works). No sprint
  of the queue has it; it is the same read that stays in `pending`.

`list_pending` sends fewer with 12 than with 2: a page of 20 among many holds fewer kinds of item.

### Since SPRINT-160

`search`, `get_claim` and the card of an entity read their notices, pointers, named entities and evidence with
one query for each kind of thing (PF15–PF17):

| Operation | Reads 2 / 12, before | after | Statements before | after |
|---|---|---|---|---|
| `search` | 28 / 110 | 16 / 16 | 142 / 552 | 82 / 82 |
| `search` answered by documents only | 39 / 134 | 23 / 23 | 198 / 673 | 118 / 118 |
| `get_claim` | 20 / 52 | 12 / 12 | 100 / 260 | 60 / 60 |

In the large network of [Plans at volume](#plans-at-volume), before and after: `search` 97 to 15 reads,
answered by documents only 53 to 20, `get_claim` 51 to 11. The reads by id enter the primary keys there.

`list_pending` also sends fewer (30 / 90 to 27 / 86): reading claims by an empty list of ids sends no query.

What still grows with its own data and no operation of the table measures: the named entities of a question
are at most 3, each with one read of its links; `get_claim` reads the root of each cause of its `causes` one by
one (the claim of the table has none); the card of an entity (`entity get`) reads one by one the targets of
the link entries of its history; a chain of merged entities costs one read for each step.

### Since SPRINT-161

The review, `list_pending`, the skills, `explore` and the pointer, gap and decision items of `pending` read
each kind of thing once for all they show (PF27–PF29). In the network of 12 areas of the table:

| Operation | Reads 2 / 12, before | after | Statements before | after |
|---|---|---|---|---|
| `explore answerable` | 16 / 74 | 8 / 9 | 82 / 382 | 41 / 46 |
| `explore popular` | 4 / 14 | 3 / 3 | 20 / 70 | 15 / 15 |
| `explore likely_gaps` | 20 / 85 | 12 / 12 | 106 / 451 | 63 / 63 |
| `explore for_me` | 26 / 114 | 15 / 16 | 133 / 583 | 77 / 82 |
| `review_queue` | 28 / 118 | 19 / 19 | 141 / 591 | 96 / 96 |
| `list_pending` | 27 / 86 | 14 / 13 | 140 / 434 | 71 / 66 |
| `list_pending` with `count_only` | 12 / 52 | 7 / 7 | 60 / 260 | 35 / 35 |
| `skill list` | 9 / 39 | 6 / 6 | 45 / 195 | 30 / 30 |
| `pending` without a tray | 35 / 105 | 29 / 49 | 173 / 523 | 143 / 243 |
| `pending` from its tray | 36 / 156 | 20 / 30 | 176 / 776 | 96 / 146 |

In the large network of [Plans at volume](#plans-at-volume), one run of each, `7dc2882` with SPRINT-160 and
after. Times are those of one machine.

| Operation | Before: ms, reads | After: ms, reads |
|---|---|---|
| `explore answerable` | over 60 000, over 83 000 | 8 800, 11 |
| `explore for_me` | over 60 000, over 84 000 | 12 000, 18 |
| `explore likely_gaps` | 1 900, 100 | 2 600, 34 |
| `explore popular` | 2 000, 14 | 1 500, 3 |
| `review_queue` | failed (`tcp recv: closed`) | 5 500, 22 |
| `list_pending` | 6 800, 7 098 | 1 700, 12 |
| `list_pending` with `count_only` | 1 500, 2 052 | 140, 7 |
| `skill list` | 430, 639 | 20, 6 |
| `pending` without a tray | 840, 567 | 690, 450 |
| `pending` from its tray | 250, 307 | 35, 10 |

`review_queue` did not fail by a search for every proposal: it searches, for the gaps of the page only, the
claim that may answer each (200 vectors), and each was read again for every row it was compared with. The
vectors are now read once and searched in statements of at most 40 (PF29).

`explore answerable` and `for_me` still spend most of their time searching by words, about 0.5 s for each
question tried: it reads every row of the index ([Row level security and the indexes](#row-level-security-and-the-indexes)).
At most 6 questions share a statement (PF29), about 3 s of the 15 s a connection may be held in this network;
so their statements grow by one for every 6 questions tried, up to the limit of the operation.

`likely_gaps` is slower than before at this size although it reads less. The cause: to find the areas with few
claims it loads every active claim of the areas, now in one statement of 93 000 rows (sorted on disk, about
95 MB, and decoded as one result), which takes about 1.5 s; the 12 statements of before, one for each area,
took about 0.7 s together. `answerable` pays the same read. Counting there without loading needs a read that
gives what decides who sees each claim, which no port has yet.

Left one by one: what each import of the review's page and each of its suggested links needs
(`imports.get`, the claims of its source, the causes of a doubt), the claims that handoffs are anchored on,
and the writes of `likely_gaps` when a prediction is new.

### Since SPRINT-162

`list_claims` reads a light row of each claim that passes its filters and then loads only the claims of its
page (PF30–PF32): three reads (the status of the network, the rows, the page) where there were two. The third
is one query for a page of any size.

The light row holds what decides who sees the claim (its area, visibility and context), what the filters and
the orders look at, and its text and source only with keywords or in the order by text. The database filters
by the areas the member reads, state, type, author, tag and dates; visibility and keywords stay in the domain,
over the rows.

In the large network of [Plans at volume](#plans-at-volume) (100 048 claims, 93 012 active; a page of 100 with
no filter), one run of each, before (`ed9c40c`) and after this change:

| `list_claims` | Before | After |
|---|---|---|
| time of the operation | 2 133 ms | 314 ms |
| query of the claims | 196 ms, every claim whole | 81 ms of rows, and the page by id |
| shared buffers of that query | 15 073 | 15 073, and about 400 of the page |
| temporary blocks read / written (sort on disk) | 25 817 / 25 843 | 0 / 0 |
| buffers in all | 66 733 | about 15 500 |

The shared buffers do not go down: every claim that passes the filters is still visited in the table, and no
index holds what the row needs. What goes is the sort of 100 MB on disk (the rows are sorted in Elixir) and the
decoding of 93 000 claims. An index-only read would need the fields of the row as columns, left for another
sprint. The claims of the bench are stored inline; a claim too large for that is still read whole from its
TOAST by the database, to take its fields out, though the row sent and decoded stays small.

With keywords the rows carry the text: the probe `claim rows with their words` takes 85 ms in the database
and 284 ms in all, against 81 and 241 without it (the texts of the bench are short).

`get_claim` asks for the proposals about its claim (`claims_area_state`, 169 buffers, 167 proposals of the
area read for 1), and the end of an import for its own (`claims_area_state`, 2 108 buffers, every proposal of
the network): the claim and the import are in `data`, so neither enters an index.

### Since SPRINT-163

The lists of documents, works, cases and pointers read a light row of each item that passes what the database
can filter, and load whole only the items of their page; what the page names is read at once (PF33–PF37). The
counter of documents waiting (`whoami`, the badge of the screens, the tray) reads rows and loads no document.

In the network of 12 areas of the table:

| Operation | Reads 2 / 12, before | after | Statements before | after |
|---|---|---|---|---|
| `custody list` | 2 / 2 | 3 / 3 | 10 / 10 | 15 / 15 |
| `work search` | 6 / 16 | 6 / 6 | 26 / 76 | 26 / 26 |
| `workflow case-search` | 5 / 15 | 5 / 5 | 25 / 75 | 25 / 25 |
| `pointer search` | 4 / 14 | 4 / 4 | 20 / 70 | 20 / 20 |

The one more of `custody list` is the read of the documents of its page.

In the large network of [Plans at volume](#plans-at-volume) (5 048 documents, 20 024 works, 2 012 cases, 2 012
pointers, 5 013 entities; pages of 100), one run of each, before (`076b0ef`) and after. Times are those of one
machine.

| Operation | Before: ms, reads | After: ms, reads |
|---|---|---|
| `work search` | 484, 103 | 185, 6 |
| `workflow case-search` | 115, 103 | 14, 5 |
| `pointer search` | 1 358, 2 014 | 25, 4 |
| `custody list` | 50, 2 | 40, 3 |
| `entity search` (not changed) | 110, 2 | 125, 2 |
| `whoami` (with its documents from rows) | 953, 678 | 901, 678 |

The query that reads the items, before (whole) and after (rows), shared buffers and temporary blocks
read / written:

| Query | Shared buffers | Temporary blocks before | after |
|---|---|---|---|
| works (20 024) | 3 505 | 2 927 / 2 932 | 0 / 0 |
| documents (5 048) | 590 | 0 / 0 | 0 / 0 |
| cases (2 012) | 423 | 0 / 0 | 0 / 0 |
| pointers (2 012) | 530 | 0 / 0 | 0 / 0 |

As with claims, the shared buffers do not go down: every item that passes the filters is still visited. What
goes is the sort of the works on disk, the decoding of the whole objects and, in `pointer search`, one read of
the destination for each pointer (now one read of the areas of all of them, 755 buffers). The page of 100 adds
its own reads by id (works 137 buffers, cases 125).

Left as they are:

- `entity search`: 125 ms and two reads with 5 013 entities, the last of the order of the sprint. It loads
  every entity of the areas (755 shared buffers, 640 temporary blocks) and would be the next to take rows.
- `whoami` and `pending` still load the standing works and the cases whole for their sources; the work items
  query of 589 temporary blocks there is theirs.
- The usage of an area (AR4) counts claims, gaps, disputes and documents in the database; the import jobs that
  are running are still read and counted. The bench does not run it (it answers the retirement of an area).
- The related works of a search read a row of every standing work, with its title and description: which
  of them carry a word of the question is decided in Elixir, as accents are not compared in SQL.

### Since SPRINT-164

The reads of one operation that only reads share one read only transaction (PF38–PF41, ADR-149): `begin`, the
network and the role, the queries, their reset and `commit`. The reads do not change. In the network of the
table:

| Operation | Statements 2 / 12, before | after | Transactions |
|---|---|---|---|
| `search` | 82 / 82 | 42 / 42 | the retrieval and its notices; the evidence; the rest of the answer |
| `search` answered by documents only | 118 / 118 | 66 / 66 | the same |
| `review_queue` | 96 / 96 | 40 / 40 | the lists; what their page names |
| `pending` without a tray | 143 / 243 | 43 / 63 | what decides if a tray serves; the answer |
| `pending` from its tray | 96 / 146 | 24 / 34 | one |
| `whoami` (its headline of `pending`) | 103 / 153 | 91 / 141 | one |
| `list_pending` | 71 / 66 | 19 / 18 | one |
| `list_pending` with `count_only` | 35 / 35 | 11 / 11 | one |
| `skill list` | 30 / 30 | 10 / 10 | one |
| `work search` | 26 / 26 | 10 / 10 | one |
| `workflow case-search` | 25 / 25 | 9 / 9 | one |
| `pointer search` | 20 / 20 | 8 / 8 | one |
| `list_claims` | 15 / 15 | 7 / 7 | one |
| `custody list` | 15 / 15 | 7 / 7 | one |
| `entity search` | 10 / 10 | 6 / 6 | one |

What is left in `search` is mostly writes (the usage of the question and, in the second row, the predicted
gap), which are units of work of their own. In `pending` what is left grows with the handoffs, each anchored
claim one read, now inside the transaction.

In the large network of [Plans at volume](#plans-at-volume), one run of each, before (`16c6c0e`, SPRINT-163)
and after. Times are those of one machine; the reads do not change.

| Operation | Before: ms, statements | After: ms, statements |
|---|---|---|
| `search` | 839, 77 | 819, 41 |
| `search` answered by documents only | 240, 109 | 210, 65 |
| `review_queue` | 5 530, 115 | 5 512, 59 |
| `list_pending` | 1 651, 60 | 1 781, 16 |
| `pending` without a tray | 678, 2 248 | 444, 464 |
| `pending` from its tray | 34, 46 | 27, 14 |
| `whoami` | 901, 3 380 | 707, 1 596 |

The longest operation with groups is far under the 15 s of one; `review_queue` takes most of its time in the
search by vectors, which is outside them. The bench reads the role and the network of each query from its
session: the same 86 queries as `tejente_app` with their network and 8 as the owner as before.

Not grouped, and why:

- The start of a request (the member and the configuration): they are read from the repo of `networks`, whose
  queries are sent bare, with no transaction nor setting around them (11 statements for 7 reads, of which only
  the access grants are of `knowledge`). A transaction would add statements.
- `explore` but for `to_review`: `answerable` and `for_me` send statements of seconds each, several, and a
  group has the time of one query. `popular` and `likely_gaps` stay as they are (`likely_gaps` writes).
- The claims that may answer the gaps of `review_queue` (the search by vectors), for the same reason.
- `whoami` as a whole: several of its parts go on after one fails.
- `get_claim`, `entity get`, `trace`, the graph and the other lists (`access list`, `role list`,
  `handoff inbox`, `list_imports`, the admin log, members and keys): not asked for by SPRINT-164.
- The ticks and the round of the trays: they write.

## The round after a change

The row of the table is a proposal, a change no source that waits for the clock follows. Since SPRINT-161
`decision` lists the proposals of all its areas in one read, so the round does not grow with them.

What SPRINT-159 changed is a change one of those sources follows (PF23–PF26, ADR-148). Each tray keeps the next
instant of each source and asks again only those of the sources the change touched; before, one touched source
asked every source. The next claim to warn is read by end through `claims_expiry`, in pages that start at 5
(PF24); before,
every active and suspect claim of every area the tray decides was read, for each tray.

Measured by hand on 2026-12-29, one tray, a `ClaimPublished`:

| | Before | After |
|---|---|---|
| claims read with 12 claims that end later | 12 | 5 |
| claims read with 200 claims that end later | 200 | 5 |
| reads of the round, network of `Operations` with 2 / 12 | 45 / 125 | 43 / 113 |
| statements of the round, 2 / 12 | 74 / 154 | 72 / 142 |

A claim the member does not see
that ends before the first one seen is still read, in pages that double up to 500 (PF25).

## The idle round

A network where nothing happened since the last round, with its content (2 / 12). Since SPRINT-158 a poll asks
first whether there is something to do and loads nothing when there is not (PF12), and the ticks of one round
share the configuration of the network (PF13, ADR-145), so it is counted apart from them.

| Round | Reads 2 / 12 | Statements 2 / 12 | Grows, fixed by |
|---|---|---|---|
| poll of the listener (once for all the networks) | 1 / 1 | 5 / 5 | no |
| poll of the trays of one network | 1 / 1 | 5 / 5 | no |
| configuration of the ticks of one round | 7 / 7 | 11 / 11 | no |
| tick `access_expiry`, `case_overdue`, `deliver_notices`, `escalate_disputes`, `expire_claims`, `expire_documents`, `expire_handoffs`, `pending_verify`, `run_imports`, `skill_follow`, `work_dependencies`, `work_overdue`, each | 2 / 2 | 12 / 12 | no |
| tick `purge_subscriptions` | 2 / 2 | 13 / 13 | no |
| tick `expire_secrets` | 4 / 4 | 16 / 16 | no |
| tick `external_notices` | 4 / 4 | 25 / 25 | no |
| tick `form_spam` (SPRINT-165) | 2 / 2 | 12 / 12 | no |
| tick `workflow_mails` | 5 / 5 | 29 / 29 | no |
| tick `index_claim_aliases` | 6 / 26 | 32 / 132 | no sprint yet |
| tick `pointer_health` | 13 / 63 | 61 / 281 | no sprint yet |

There are 19 processes. In a minute, one idle network costs a node 12 polls of its trays (one every 5 s), one
load of its configuration and one tick of each process (every 60 s):

| A minute of one idle network | Reads 2 / 12 | Statements 2 / 12 |
|---|---|---|
| before (`7dc2882`) | 334 / 404 | 860 / 1180 |
| after SPRINT-158 | 77 / 147 | 391 / 711 |
| after SPRINT-165 (`form_spam`) | 79 / 149 | 403 / 723 |

The poll of the listener adds 12 reads and 60 statements a minute to the node, whatever the number of networks.
Each tick includes what the node pays once whatever the number of networks (its lock and the list of active
networks: 1 read and 7 statements), 19 reads and 133 statements of the figures of a minute, so do not multiply
them by the number of networks. What still grows with 12 areas is `index_claim_aliases` and `pointer_health`.

The configuration is loaded once by round because the ticks of the same interval fall on the same instants. A
round longer than 30 s, from a slow network, loads it again, and so does every process that finds something to
do: the shared one only says whether there is something (PF13, ADR-145). The idle figures above do not count
those, as an idle network has nothing to do.

## Plans at volume

How PostgreSQL runs the product's queries in a large network (SPRINT-156, PF9–PF11; product code of
`7dc2882`, 2026-12-29). What is compared between two runs is the plan, the rows and the buffers; the times are
those of one machine, only a guide.

Run it from the umbrella root, with a Docker engine already running:

    scripts/bench_queries.sh                # about 5 minutes; --size small takes about 15 s

It starts a Postgres of its own (`pgvector/pgvector:pg17`, a free port on `127.0.0.1`), fills it, explains
what the read operations send and removes the container and its data, also when it fails or is interrupted.
The limits are at the top of the script. It writes to `_build/bench/<UTC time>/` (`--out DIR` for another
folder): `report.txt`, the summary, and `report.json`, every distinct query with its parameters (cut), who
sent it and its whole plan. To compare before and after a change, run it on both commits and compare the two
folders, query by query by its text (the order, by time, and the ids of the template network change).

**What is measured.** A large network (100 048 claims, 500 455 events, 20 012 handoffs, 20 024 works,
5 048 documents with 20 012 fragments, 10 084 vectors of 1536 dimensions, 20 024 usage entries, about 2 000
proposals waiting) and five small ones with a hundredth of it each. The rows are those the product wrote in a
template network of 12 areas, multiplied in SQL with a fixed seed
(`apps/tejente_web/test/support/bench/seed.sql`). Each distinct SELECT of the read operations of
`Operations` is explained with the role and network setting read from the session that sent it (`tejente_app`
for the knowledge tables), with its own parameters, in a read-only transaction that is rolled back; what locks
rows or has effects would be planned and not run (no read operation sends one). Some adapter queries that no
read operation sends are run too (`probe: …`). The scheduled ticks and the tray round are not measured: they
write. The plan is the one of those parameters; a long-lived connection may reuse a generic one.

**The first run.** 266 s of 900 s. Highest memory of the container 734 MiB of 2 GB (no swap), of the Elixir
side 2.6 GB (outside the container); data of the container 2.4 GB; 63 GB of disk free after it, 65 before.
`docker inspect`: `NanoCpus=2000000000 Memory=2147483648 MemorySwap=2147483648`, `shared_buffers=512MB`,
`maintenance_work_mem=256MB`, `max_connections=10`, no parallel workers, the port on `127.0.0.1` only. The
seed takes 42 s.

### Operations that do not end

| Operation | What happens |
|---|---|
| `explore answerable`, `explore for_me` | more than 60 s and 420 000 statements: a walk of the graph for each claim (84 812 reads of `edges`). Ends since SPRINT-161 |
| `review_queue` | `internal_error`: one vector search for the gaps of the page took 46 s, over the 15 s a connection may be held. Ends since SPRINT-161 |

### Slowest queries

| # | ms | rows read / returned | What the plan does | Asked by |
|---|---|---|---|---|
| 1 | 45 809 | 2 118 600 / 4 000 | `Seq Scan` of `vector_index` once for each gap of the page (`nearest_each`) | `review_queue` |
| 2 | 887 | 107 908 / 250 | `Seq Scan` of `lexical_index` | `search` |
| 3 | 114 | 105 048 / 100 048 | `Seq Scan` of `claims`: every claim, to show a page | `list_claims` |
| 4 | 58 | 520 010 / 1 | `events_pkey` walked backwards past the rows of other networks | `head`, small network |
| 5 | 48 | 10 593 / 250 | `Seq Scan` of `vector_index` | every search by meaning |
| 6 | 43 | 520 278 / 20 | `events_pkey`, the same walk | recent by type, small network |
| 7 | 31 | 7 417 / 2 032 | `events_stream` | `list_pending` |
| 8 | 30 | 4 024 / 13 | `work_items_area_state`, then `data @>` as a filter | open works of the claims found |
| 9 | 29 | 105 048 / 0 | `Seq Scan` of `claims` | claims by `vault_ref` |
| 10 | 28 | 7 417 / 5 525 | `events_stream` | `whoami`, `pending` |

### Row level security and the indexes

As `tejente_app` a condition whose function is not leakproof is not used to enter an index. From `pg_proc`
(PostgreSQL 17.12), of the operators the queries use: leakproof are `texteq`, `int4eq`, `int8gt` and the
comparisons of `timestamptz`; not leakproof are `@>` of `jsonb` and of arrays, `@@` (`ts_match_vq`), `->>`,
`->`, `?`, `#>` and `<=>`.

**The GIN index of the words cannot be entered** (`lexical_index_tsv`), and since SPRINT-175 the search by words
does not ask it: it reads a table of words ([Since SPRINT-175](#since-sprint-175)). What follows is the first run. The owner plan below is only the
contrast (the owner has no policy); "only the GIN" drops the other indexes and turns the sequential scan off,
in a transaction that is rolled back.

| Query | As `tejente_app` | Owner |
|---|---|---|
| words of a question, as planned | `Seq Scan`, 747 ms | `Seq Scan`, 772 ms (common words) |
| the same, only the GIN | `Seq Scan` still, 995 ms | `Bitmap Index Scan lexical_index_tsv`, 528 ms |
| one rare word, as planned | `Seq Scan`, 42 ms | `lexical_index_tsv`, 0.45 ms |
| the same, only the GIN | `Seq Scan` still, 171 ms | `lexical_index_tsv`, 0.35 ms |

    Limit > Sort > Aggregate > Sort > Subquery Scan > Aggregate > Sort > Result > Nested Loop >
      [Aggregate > Function Scan | Seq Scan on lexical_index]

**`jsonb @>` cannot use a GIN index either.** With `gin (data jsonb_path_ops)` made for the test on
`work_items` (and rolled back), the query of the open works of some claims:

| Plan | As `tejente_app` | Owner |
|---|---|---|
| as planned | `work_items_area_state`, 35 ms, 3 375 buffers | `work_items_area_state`, 31 ms |
| only the GIN | `Seq Scan on work_items`, 61 ms | `Bitmap Index Scan` on the GIN, 0.59 ms, 397 buffers |

### Candidates of SPRINT-157

| Candidate | What the plan says (large network unless said) |
|---|---|
| `events` by (network, seq) and type | all through `events_pkey`: here `head` reads 1 row for 1, `read_after` of the last 50 reads 50 for 50 and recent by type 238 for 20; for a small network `head` reads 520 010 for 1 and recent by type 520 278 for 20 |
| `handoffs` | `Seq Scan`, 21 012 rows for 0, 100 or 212: every condition is on `data` |
| `work_items` `data @>` | 4 024 rows of the area and state for 13; a GIN would not be used |
| `document_fragments.vector_id` | `Seq Scan`, 21 012 rows for 12 |
| `usage_log` by claim | `Seq Scan`, 21 026 rows for 0; by area and date it enters `usage_log_at` (355 for 55) |
| `documents` by `vault_ref`, content or end of custody | `Seq Scan`, 5 298 rows for 1, 1 or 0: the conditions are `@>` or `->>` |
| `claims` by `vault_ref` | `Seq Scan`, 105 048 rows for 0: `->>` |
| `lexical_index` | above: an index would not be used; the sequential scan reads every network |
| `vector_index` | no plan of the run uses its HNSW index: planner cost, neither row level security nor the operator class (below) |

**The HNSW index is usable under row level security** by a session that is not the owner; the planner does not
choose it. Vectors of 1536 dimensions are kept in TOAST, so the planner sees 78 pages of heap (10 584 of TOAST)
and prices the `Seq Scan` too low: cost 688, 26.9 ms and about 36 000 buffers, against cost 1143, 5.5 ms and
about 8 600 buffers through the index with `enable_seqscan` off. Found in the review of SPRINT-156, measured
apart with 10 600 random vectors and no filter by area or kind.

### Since SPRINT-157

One result for each candidate (PF22, ADR-146). The same run, size full, before (`bench` of `7dc2882`) and after;
"small" is a network with a hundredth of the rows. Times are those of one machine.

| Candidate | Result | Before: plan, rows read / returned, buffers, ms | After |
|---|---|---|---|
| `events` head, small | **index** `events_network_seq` (network, seq) | `events_pkey` backwards, 520 010 / 1, 44 688, 80 | `Index Only Scan events_network_seq`, 1 / 1, 4, 0.02 |
| `events` head, large | same index | `events_pkey`, 1 / 1 | `events_network_seq`, 1 / 1, 5, 0.02 |
| `events` `read_after`, large | no change | `events_pkey`, 50 / 50 | `events_pkey`, 50 / 50, 7, 0.02 (a small network enters `events_network_seq`, checked apart: 50 / 50) |
| `events` recent by type, small | same index | `events_pkey`, 520 278 / 20, 44 706, 36 | `events_network_seq`, 269 / 20, 28, 0.04 |
| `events` recent by type, large | no change | `events_pkey`, 238 / 20 | the same |
| `events` (network, type, seq) | **left out**: no plan of the large network used it | | |
| `handoffs` of some sides | **columns** `sender`, `recipient`, `expires_at` and their indexes | `Seq Scan`, 21 012 / 212, 2 103, 3.3 | `BitmapOr` of the three, 212 / 212, 212, 0.2 |
| `handoffs` that ended | same | `Seq Scan`, 21 012 / 0, 2 103, 5.1 | `handoffs_expiry`, 0 / 0, 4, 0.02 |
| `handoffs` somebody wrote in | **left out**, for another sprint: `@>` on the list of messages needs a side table of its own; asked when somebody sends or replies | `Seq Scan`, 21 012 / 100, 3.5 | the same, 4.4 |
| works of some claims | **side table** `work_claims` | `work_items_area_state`, `data @>` as a filter, 4 024 / 13, 3 375, 45 | `work_claims_pkey`, `work_items_unlinked`, `work_items_pkey`, 86 / 13, 233, 0.4 |
| `document_fragments` by vector | **index** `document_fragments_vector` (network, vector) | `Seq Scan`, 21 012 / 12, 752, 2.8 | `Index Scan`, 12 / 12, 8, 0.1 |
| `usage_log` by claim | **left out**: `$2 = ANY(areas)` and `$3 = ANY(result_ids)` are arrays, no btree; the purge and the screens of one claim ask, not a search | `Seq Scan`, 21 026 / 0, 8 | the same |
| `documents` by `vault_ref`, content, end of custody | **left out**: `@>` and `->>`; columns or a side table, for another sprint | `Seq Scan`, 5 298 rows, under 2 | the same |
| `claims` by `vault_ref` | **left out**: `->>`; for another sprint | `Seq Scan`, 105 048 / 0, 21 | the same |
| `lexical_index` | **left out**: proposed ADR-147. A btree by network already exists | `Seq Scan`, 107 908 / 250 | the same |
| `vector_index` | out of scope (settings of the index) | | |

The sides of a handoff and the claims of a work are read from their new place only when the row has been filled;
the others still from `data` (the partial index of the works, the NULLs of `handoffs_expiry`), so the plans
above, on rows all filled, are those after the migrations, which fill the old rows.

**What writes pay.** Indexes of each table, before and after: `events` 4 to 5, `handoffs` 1 to 4, `work_items` 3
to 4 (the new one is empty once filled), `work_claims` new with 2 (`work_claims_work` serves the delete the
trigger and the cascade make), `document_fragments` 2 to 3. A write of a handoff or a work also fires a trigger.

### Since SPRINT-175

The search by words reads `lexical_words` (PF43, ADR-147): equality of text is leakproof, so it enters a btree
under row level security. The same run, size full, one machine, before (`b29b8d5`) and after:

| Large network (102 751 rows of `lexical_index`) | Before | After |
|---|---|---|
| search of one question: plan | `Seq Scan` of `lexical_index` | `Index Only Scan lexical_words_pkey` |
| the same: ms, shared buffers | 775, 6 764 | 98, 4 423 |
| 6 questions in one statement (`explore`): ms, buffers | 3 082, 40 584 | 361, 13 203 |
| `search`, the whole operation | 852 ms | 654 ms |
| `search` answered by documents only | 231 ms | 81 ms |
| `explore answerable` | 10 151 ms | 4 264 ms |
| `explore for_me` | 12 592 ms | 6 626 ms |

Statements and reads of each operation do not change. 6 questions still share a statement (PF29): each takes
some 60 ms here, and more in each statement would only save a statement in every 6 questions.

**What it costs**, measured apart, in a Postgres 17 container on the same machine:

| | Before | After |
|---|---|---|
| size, 102 000 texts of 8 to 39 words (2.2 million words) | `lexical_index` 82 MB | and `lexical_words` 178 MB, 272 MB of indexes |
| a write of one text, each in its transaction (2 000, two runs) | 0.9–1.0 ms, 1.5 KB of WAL | 0.9–1.5 ms, 8.9 KB |
| import of 500 texts and their run | 2.7–3.0 s | the same: it writes no text of the search |
| approval of those 500 proposals | 5.2–5.4 s, 4.7 MB of WAL | 5.2–5.6 s, 8.6 MB |
| the migration that writes the words of 102 000 rows | — | 12 to 24 s over several runs |

- **Texts without words** (`lexical_words_pending`, PF44). A text the migration cannot write does not stop it:
  it is listed, and the search reads the listed ones from `lexical_index` by their primary key. With none listed
  it reads nothing there: the same run of the bench with that branch gave 94 ms for one question (98 without
  it), 362 ms for 6 (361) and the same buffers. The writes above were measured before the trigger also removed
  the text from that list.
- **Before a vacuum.** With a fifth of the texts of the large network written again and no vacuum, the search of a
  question of 8 words took 167 ms instead of 64: the index is read with the table. The migration vacuums after
  writing the old words; later writes wait for autovacuum.
- **A change of area** writes the words of the text again. Updating the column in place, which the index holds,
  took 0.17–0.20 ms and 8.7–9.3 KB of WAL for each text, against 0.14–0.15 ms and 9.1–9.2 KB.
- **In the fill** of those 102 000 rows, asking each batch which rows have no words made the migration take 75 s
  instead of 12, and looking for them before an `ANALYZE` of the new table took 52 s instead of 0.1 s: the
  batches walk the primary key, and the table is analyzed before the check.

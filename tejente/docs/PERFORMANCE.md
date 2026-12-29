# Performance: queries per operation

What each important operation asks PostgreSQL, and what a network where nothing happens costs. Measured on the
product code of commit `7dc2882` (SPRINT-155, 2026-12-29). No time is measured here: counts do not depend on
the machine. Times and query plans are SPRINT-156.

## How to read the numbers

- **Reads**: statements that read a table (a `SELECT` or `WITH` with a `FROM`).
- **Statements**: everything sent. A read on its own is about five statements (`begin`, the network and the
  role, the query, their reset and `commit`; `shared/infrastructure/sql.ex`).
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
| `search` | 6 / 36 | 28 / 110 | 142 / 552 | SPRINT-160 |
| `search` answered by documents only (evidence) | 2 / 5 | 39 / 134 | 198 / 673 | SPRINT-160 |
| `explore answerable` | 2 / 12 | 16 / 74 | 82 / 382 | SPRINT-161 |
| `explore popular` | 6 / 20 | 4 / 14 | 20 / 70 | SPRINT-161 |
| `explore likely_gaps` | 3 / 13 | 20 / 85 | 106 / 451 | SPRINT-161 |
| `explore for_me` | 10 / 20 | 26 / 114 | 133 / 583 | SPRINT-161 |
| `review_queue` (`explore to_review`) | 2 / 12 | 28 / 118 | 141 / 591 | SPRINT-161 |
| `get_claim` | 2 / 12 | 20 / 52 | 100 / 260 | SPRINT-160 |
| `list_claims` | 2 / 12 | 2 / 2 | 10 / 10 | no |
| `list_pending` | 9 / 20 | 30 / 90 | 155 / 454 | SPRINT-161 |
| `list_pending` with `count_only` | 9 / 49 | 12 / 52 | 60 / 260 | SPRINT-161 |
| `skill list` | 2 / 12 | 9 / 39 | 45 / 195 | SPRINT-161 |
| `custody list` (documents) | 8 / 48 | 2 / 2 | 10 / 10 | no |
| `work search` | 4 / 24 | 6 / 16 | 26 / 76 | SPRINT-163 |
| `workflow case-search` | 2 / 12 | 5 / 15 | 25 / 75 | SPRINT-163 |
| `pointer search` | 2 / 12 | 4 / 14 | 20 / 70 | SPRINT-163 |
| `entity search` | 3 / 13 | 2 / 2 | 10 / 10 | no |
| `whoami` | 17 / 97 pending | 23 / 33 | 103 / 153 | no sprint yet |
| configuration of one request | | 8 / 8 | 12 / 12 | no |
| `pending` without a tray | 17 / 97 | 35 / 105 | 173 / 523 | SPRINT-161 |
| `pending` from its tray | 17 / 97 | 36 / 156 | 176 / 776 | SPRINT-161 |
| one round of the trays after a change | | 20 / 30 | 49 / 59 | SPRINT-159 |

"No" means the number of queries does not grow, not that the operation is cheap: `list_claims`, the document
list and `entity search` load everything in one query and cut after (SPRINT-162, SPRINT-163).

### What repeats, and what a mark does not cover

Read from the failures' list of repeated queries, for whoever takes each mark off.

- `search`, `get_claim`: entities, claims, pointers, their revisions, disputes and documents, one by one.
- `explore`: claims and gaps by area, a walk and a cached question by claim, a vector search by question
  tried (`answerable`, `likely_gaps`). SPRINT-161 names the areas, the walks and the usage vectors, not the
  searches by question.
- `review_queue`, `list_pending`: claims and gaps by area, walks, claims, pointers and skills one by one.
- `skill list`: versions and **installs** of each skill (SPRINT-161 names the versions).
- `work search`, `case-search`, `pointer search`: what is read to show each item of the page (linked claims,
  the work of a case, the destination of a pointer). SPRINT-163 plans light rows for the list, which alone
  does not remove these.
- `pending`: items read one by one, among them the claims that handoffs are anchored on.
- `whoami`: one read for each handoff anchored on a claim (PF5 leaves the anchors other than works). No sprint
  of the queue has it; it is the same read that stays in `pending`.
- One round of the trays: the claims of each area, to find the next one to expire.

## The idle round

A network where nothing happened since the last round, with its content (2 / 12).

| Round | Reads 2 / 12 | Statements 2 / 12 | Grows, fixed by |
|---|---|---|---|
| poll of the listener (once for all the networks) | 1 / 1 | 5 / 5 | no |
| round of the trays of one network | 11 / 11 | 27 / 27 | no |
| tick `access_expiry`, `case_overdue`, `escalate_disputes`, `expire_claims`, `expire_documents`, `expire_handoffs`, `pending_verify`, `run_imports`, `skill_follow`, `work_dependencies`, `work_overdue`, each | 10 / 10 | 24 / 24 | no |
| tick `deliver_notices` | 10 / 10 | 24 / 24 | no |
| tick `purge_subscriptions` | 10 / 10 | 25 / 25 | no |
| tick `expire_secrets` | 12 / 12 | 28 / 28 | no |
| tick `external_notices` | 12 / 12 | 37 / 37 | no |
| tick `workflow_mails` | 13 / 13 | 41 / 41 | no |
| tick `index_claim_aliases` | 14 / 34 | 44 / 144 | no sprint yet |
| tick `pointer_health` | 21 / 71 | 73 / 293 | no sprint yet |

There are 18 processes. In a minute, one idle network costs a node 12 rounds of its trays (a poll every 5 s)
and one tick of each process (every 60 s): **334 reads and 860 statements** with 2 areas, **404 and 1180** with
12. The poll adds 12 reads and 60 statements a minute to the node, whatever the number of networks. Each tick of
one network includes the load of its configuration (8 reads), and so does each round of its trays (SPRINT-158).
Each tick also includes what the node pays once whatever the number of networks (its lock and the list of active
networks), so do not multiply these figures by the number of networks.

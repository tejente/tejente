# Architecture decisions

ADR-001 … ADR-029 were taken for the first implementation of the core: the paths and packages they name
are those of that code, which is in the git history. Domain ADRs 002, 003, 005–015, 017–019 and 025–029
stay valid unless a later ADR changes them.

## Post-MVP review list

Decisions taken to ship the MVP that must be reviewed with real usage:

| ADR | What to review | Trigger |
|---|---|---|
| ADR-001 | Elixir/OTP for the process layer | Thousands of areas with live timers, federation, AME |
| ADR-004 | Asynchronous projections | In-transaction indexing too slow |
| ADR-006 | `duplicate` disputes do not change state (deviates from the design doc) | Owners ignore duplicate notices |
| ADR-007 | Expired claims included by default in `search` | Users find them noisy |
| ADR-007 | `UsageLog` outside the event store | Audits need queries in `history` |
| ADR-007 | Notes and translations not searched | Multilingual organizations |
| ADR-007 | No federation | Second instance or AME integration |
| ADR-007 | Fixed search weights and thresholds | First real query logs |
| ADR-008 | Gap thresholds (`gapSimilarity`, `areaConfidence`) | First real gap logs |
| ADR-008 | No immediate notice to owners on new gaps | Gaps left unattended for weeks |
| ADR-008 | `applies` links carry no causes | Owners expect procedures to react to policy changes |
| ADR-008 | External nodes not validated | A node registry (projects, clients) exists |
| ADR-011 | Compaction of `claim_states` | The table becomes large enough to hurt storage or `listAt` speed |
| ADR-014 | Vault coverage and role templates as `likely_gaps` signals | Owners say the suggested gaps miss whole topics |
| ADR-019 | Reindexing tool: until then the embedding model cannot change once there is data | Before the first change of embedding model |
| ADR-015 | `continuous` mode with connectors and source watchers | First customer with a system that is the source of truth (SAP, Confluence…) |
| ADR-015 | Natural-language `context` resolved through an entity registry | Users struggle to give node ids |
| ADR-015 | Extraction of draft documents | Owners ask to review drafts before approval |
| ADR-015 | Contradiction detection in reconciliation | Imports often update claims that are really contradicted |
| ADR-005 | `renew` of a claim also clears the cause of a dispute still open on what it depends on | Before several owners use disputes |
| ADR-028 | Thresholds measured with a dozen Spanish sentences; facts compare only numbers and negations | Real query logs, another language, or updates dropped as duplicates |
| ADR-029 | Same question = same words (Spanish and English lists); synonyms open a second gap | Many `duplicate` closings, or another language: ask the language model |
| ADR-026 | Forbidden data is checked on claims, not on files: documents reach the model and the vault as sent | Documents with personal data are imported |
| ADR-026 | `popular` and `likely_gaps` show the wording of other people's questions | Questions can be sensitive: before real users |
| ADR-026 | Anyone who sees a claim can make it suspect by importing another content from its location | Used by many people or by unattended agents |
| ADR-026 | No fetching of URLs; webhook calls are not signed | The webhook crosses a network |
| ADR-099 | PDFs are read by a program that runs as the server's own user, with network | A network takes PDFs from strangers, or a Poppler flaw with no fix is exploitable: a separate user or service |
| ADR-099 | No OCR: a scan is refused | Scans are what people send |
| ADR-026 | No tool shows the state of an import job; a failed one is silent | An import fails and nobody notices |
| ADR-102 | A shredded file key stays in the database's write-ahead log and backups; with the master key and a copy of the object it opens again | A legal demand that erasure reaches backups |
| ADR-025 | `source.official` is whatever the caller states; only the owner's review checks it | A protected area approves without reading the source |
| ADR-025 | `to_review` lists neither expired and suspect claims nor gaps without an area | Owners miss renewals, or unassigned questions pile up |
| ADR-024 | Tokens in the configuration file: no expiry, rotation means editing it and restarting | More than a handful of actors, or a single sign-on |
| ADR-024 | No TLS or rate limiting in the server: a reverse proxy must provide them | The server is reachable from outside one machine |
| ADR-024 | Context nodes have no visibility rules | Projects need their own audiences |
| ADR-023 | Two first reports of one question at the same time create two gaps, even in one area | Owners see duplicate gaps |
| ADR-023 | A `decide` item that fails for a passing database error is stored as the result of its `requestId` | The MCP server is exposed to real load |
| ADR-023 | Deadlocks and lost connections are not retried | They show up in logs |
| ADR-021 | `AreaGuideStore.similar` returns recent examples, not similar ones | Extraction ignores relevant older examples |
| ADR-022 | No stemming and no fuzzy matching (`pg_trgm`) in lexical search | Users miss claims by plurals or typos |
| ADR-022 | Vectors up to 2000 dimensions; larger models need `halfvec` | A company wants such a model |
| ADR-017 | One global lock serializes `depends_on` links and merges | Imports or users create links in bulk |
| ADR-018 | No tool removes a link, so a merge refused for a cycle cannot be unblocked | The first refused merge |
| ADR-017 | `link` target states and `duplicate` disputes are not re-checked inside the lock | Before several people write at once |
| ADR-017 | A `decide` batch is not idempotent if interrupted; concurrent `runImports` are not excluded | The MCP server retries calls, or more than one worker runs |

## ADR-001: TypeScript + PostgreSQL for the MVP

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** The design assumed Elixir/OTP (one steward process per area, timers, PubSub). The MVP targets small organizations (e.g. architecture studios).
- **Decision:** Build the MVP in TypeScript with PostgreSQL + pgvector. Keep all state in Postgres (events, projections, queues). No in-memory processes.
  - Single writer per area → transaction-scoped advisory lock per area.
  - Expiry timer → periodic sweep on `valid_until`.
  - Suspicion cascade → recursive query inside the same transaction.
  - Notifications → `LISTEN/NOTIFY` or an outbox table.
  - Background jobs → a Postgres-based queue.
- **Consequences:** Faster delivery, mature MCP SDK, simple deployment.
- **Revisit when:** thousands of areas with live timers, federation between instances, integration with AME, or a highly reactive review UI. Then reimplement only the process layer in Elixir.

## ADR-002: Core as a frontend-agnostic hexagonal library

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:** The core (domain + use cases + ports) is a pure TypeScript package with no infrastructure dependencies (no AWS SDK, no Postgres driver, no MCP SDK).
  - One use case per tool, plus background processes as normal use cases.
  - Triggers (cron, scheduled function, worker) are adapters.
  - The per-area single writer is a port (`AreaLock`), not a Postgres detail.
  - Global invariants are tested in the core with in-memory adapters.
- **Consequences:** MCP server, HTTP API and web are thin delivery layers. Hosting (AWS Amplify, a container, etc.) is a deployment choice, not an architecture choice.

## ADR-003: English as the project language

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** The project will be open source.
- **Decision:** Code, tool names, spec, README and skills are in English. `GLOSSARY.md` is the reference vocabulary. Existing Spanish design docs remain as history.

## ADR-004: Core ports, synchronous projections and in-transaction indexes

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - The core defines 14 ports in 5 groups (see `ports.ts`): persistence and consistency, search, AI, sources and files, environment.
  - `UnitOfWork.inArea` takes the area lock and opens one transaction. It is the only way to run a write use case.
  - Projections are updated **synchronously**, in the same transaction as their events.
  - Vector and lexical indexes are updated **in the same transaction** (pgvector), with no intermediate queue.
  - Out of the ports: the scheduler (cron or scheduled functions call use cases), the MCP protocol (an inbound adapter) and federation (post-MVP).
- **Consequences:** Reads are always consistent with writes; no lag, no reconciliation jobs. Write latency includes embedding and indexing.
- **Revisit when:** write volume makes in-transaction indexing too slow. Then move to asynchronous projections fed from the event store, without changing the ports.

## ADR-005: `propose` and `decide` rules

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - Three more ports: `IdempotencyStore`, `ForbiddenDataDetector`, `AreaGuideStore`.
  - Every write takes a `requestId`; a repeated request returns the stored result.
  - Direct publication in open areas uses the same function as `decide(approve)`.
  - Vault writes happen before the transaction (content-addressed, so retries are harmless).
  - Cascades lock every area they touch: walk the graph read-only, lock those areas in a stable order, walk again inside the transaction; if the set changed, retry.
  - `decide` runs each batch item in its own transaction and reports each result.
  - Disputes are resolved with `decide`: `approve` = the claim stands (dispute dismissed); `archive` = the dispute is upheld.
  - Ids carry their kind as a prefix (`claim_`, `gap_`, `dispute_`), so `decide` knows the target type.
  - A change does not create a new id: the claim keeps its id and gets a new version; the candidate is archived with `mergedInto`.
- **Suspicion causes** are `{root, origin, ref?}` (origin: `change` · `archive` · `expiry` · `dispute` · `source_changed`), not bare claim ids, so resolving one origin never clears another from the same root:
  - `renew` of a root clears its causes except `dispute`.
  - A dismissed dispute clears only the causes with its own `ref`.
  - An upheld dispute adds an `archive` cause first, then removes the `dispute` cause.

## ADR-006: `dispute` and dispute resolution

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - **One open dispute per claim.** Later reports, of any type, are added as evidence (`DisputeEvidenceAdded`) and their reporters are notified on resolution.
  - **`doubtful`:** the claim becomes `disputed`; dependents get a `{root, "dispute", disputeId}` cause.
  - **`contradiction`:** one record covers both claims; both become `disputed` and both cascade.
  - **`duplicate`:** no state change and no cascade (a duplicate is not false). The owner gets a merge hint. Deviation from the internal design doc.
  - **Escalation deadline:** `policy.escalationDeadline`, default 14 days. Escalation itself is a background process (`escalateDisputes`), out of this use case.
  - **Resolution with `decide`:**
    - `approve` dismisses: derived causes are cleared first, then the claims are restored to their previous state.
    - `archive` upholds: the disputed claim is archived (dependents get an `archive` cause), the `against` claim is restored.
    - A `duplicate` is upheld with `merge`, which closes it; `archive` on a duplicate dispute is refused.
  - Validation errors are thrown as `DomainError` (single-target use case); `propose` keeps returning violations because it can report several at once.

## ADR-007: `search` for the MVP

- **Date:** 2026-12-10
- **Status:** Accepted for the MVP — **review after the MVP** (see the review list at the top)
- **Decision:**
  - Hybrid retrieval: meaning (`VectorIndex`) and terms (`LexicalIndex`) in parallel, fused by reciprocal rank (`1 / (rrfK + rank)`, `rrfK = 60`), over-fetching `limit × 5` before filtering.
  - Filters after loading: visibility (invisible claims are never returned or counted), states, scope (a claim without country or language applies everywhere). Only `kind: "claim"`.
  - State weights: `active` 1 · `suspect` / `disputed` 0.8 · `historical` 0.5 · `expired` 0.3.
  - Every non-active result carries a `notice` built from its suspicion causes, open dispute, expiry or effective date. A cause whose root the actor cannot see is explained without naming it.
  - `answered` = an `active` result reaches `answerThreshold` in meaning similarity. Every query is recorded in `UsageLog`.
- **MVP choices to review later:**
  1. **Expired claims are included by default**, ranked last (invariant 6: mark, never hide). The original tool catalog excluded them by default. *Review:* do users find them noisy? Measure clicks on expired results.
  2. **New `UsageLog` port, append-only and outside transactions**, instead of usage events in the event store. Queries do not change domain state, so they should not open transactions or take area locks. *Review:* if audits need usage in the same stream as domain events (`history` with `includeQueries`), add an adapter that also writes them as events.
  3. **Only claims are returned.** Notes and translations are not searched. *Review:* attach notes to their claim, and return the translation when `scope.language` matches.
  4. **No federation** (`federated` parameter not accepted). *Review:* together with AME and ADR-001.
  5. **Fixed weights and thresholds** (state weights, `rrfK`, `answerThreshold`). *Review:* tune with real queries.

## ADR-008: `report_gap` and `link`

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision — `report_gap`:**
  - A question joins an existing gap (`open`, `proposed` or `predicted`) above `gapSimilarity` that also asks for the same thing in words (ADR-029); otherwise a new gap is created. Resolved and closed gaps are never joined.
  - A predicted gap that someone actually asks becomes real (`GapPromoted`): this measures whether `explore` predicts well.
  - `count` = distinct people who asked, not reports.
  - Area: the suggested one, else the area of the most similar claim above `areaConfidence`, else none (lock name `_unassigned`).
  - Gaps live in the same `VectorIndex` with `kind: "gap"`; `IndexFilter` gains `kinds`, and `search` and duplicate detection filter `kinds: ["claim"]`.
  - No subscription record: `requesters` is the subscription. `decide` notifies them on resolution or closing.
  - No immediate notice to the owner: gaps reach the inbox and the weekly digest.
- **Decision — `link`:**
  - Types `depends_on` · `uses` · `applies`. `translates` is only created by `propose` (type `translation`).
  - `to` is always a visible claim, not `proposed`, `rejected` or `archived` (a merged claim points to its survivor). `from` is a visible claim or an external node `kind:id`.
  - No `depends_on` cycles, direct or indirect (invariant 8).
  - Immediate inheritance: the source takes the target's causes (same roots), plus `{to, "expiry"}` or `{to, "dispute", id}`, and propagates them downstream.
  - `applies` links carry no causes, because cascades do not follow them; otherwise an inherited cause could never be cleared.
- **Known limitations:** two concurrent first reports of the same question in different areas can create two gaps (merge later with `close_gap` reason `duplicate`). External nodes are not validated against a registry.

## ADR-009: Transactional outbox and no external calls inside transactions

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** Notices were delivered after commit, so a crash between commit and delivery lost them. Some embeddings were computed with area locks held, so a slow embeddings API blocked writers.
- **Decision:**
  - New port `OutboxStore`. Use cases call `ctx.notify(tx, …)`, which enqueues the notice **in the same transaction** as its effects. A rolled-back write leaves no notice.
  - New background process `deliverNotices`: reads pending notices, groups them into **one digest per recipient**, delivers them and marks them delivered. A failed delivery stays pending and is retried on the next run. Delivery is **at-least-once**: recipients must tolerate an occasional duplicate digest.
  - **Rule: no external call while area locks are held.** Embeddings, vault writes and notifier calls happen before or after the transaction. `indexClaim` now requires the vector from the caller. `test/transactions.test.ts` enforces the rule for every use case.
- **Consequences:** In PostgreSQL the outbox is a table written in the same transaction; `deliverNotices` runs as a scheduled job (e.g. every minute).

## ADR-010: Background processes for expiry and dispute escalation

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** Expiry dates and dispute deadlines only matter if something acts on them.
- **Decision:**
  - The core exposes `expireClaims` and `escalateDisputes` (`use-cases/background.ts`). The host schedules them, like `deliverNotices`. Both run as actor `system:scheduler`.
  - Both are **safe to re-run**: each item is re-checked inside its own transaction.
  - `expireClaims`:
    - Warns the claim owner `expiryWarning` before expiry (default `P14D`). It sends one warning per `validUntil`, tracked in `Claim.expiryWarnedFor`, so a renewal re-arms it.
    - At `validUntil` the claim becomes `expired` and its dependents (`depends_on`/`uses`) become suspect with cause `{origin: "expiry"}`. A renewal clears that cause.
  - `escalateDisputes`:
    - An overdue open dispute climbs the chain **claim owner → area steward → area owner**. Repeated roles are skipped. Past the top it only reminds.
    - Each step raises `escalationLevel`, sets a new deadline from the area's `escalationDeadline` (default `P14D`) and notifies the reporters.
    - Escalation **never changes the claim's state**: the decision stays human.
  - New optional field `Area.steward`.
- **Consequences:** In PostgreSQL these run as scheduled jobs. Concurrent runs are safe because of the area locks and the re-checks.

## ADR-011: trace, history and the temporal projection

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** `history` must show a claim or an area "as it was on a date". Events only carry what changed, so replaying them cannot rebuild the full state.
- **Decision:**
  - **Temporal projection `claim_states(id, recordedAt, snapshot)`**:
    - Append-only. `ClaimStore.save` writes it in the same transaction (ADR-004).
    - New port methods `getAt(id, at)` and `listAt(area, at)`.
    - Rejected alternative: full snapshots inside every event. It would change every `emit` call.
  - **`trace`**:
    - Breadth-first walk with `direction` (default down), `depth` (default 3, max 10) and `types`.
    - Returns a flat tree (each node has a `parent`) plus a summary by node kind and state. External nodes are shown as they are.
    - Nodes the actor cannot see are replaced by `hidden-N` and counted. Their visible descendants hang from the placeholder. Hiding them silently would make an impact look smaller.
  - **`history`**:
    - Events of a claim, including its disputes, or of an area, as readable lines. Events of claims the actor cannot see are left out.
    - `at` returns the snapshot(s) of that date.
    - `openSource` opens the vault copy, or returns location + fingerprint with `copy: false`.
    - `includeQueries` needs `canAudit`. Reading the query log is itself recorded (`UsageEntry.kind = "audit"`).
  - New `UsageLog.list(filter)`.
- **Consequences:** In PostgreSQL `claim_states` is a table with an index on `(id, recorded_at)`. `listAt` takes the claims that were ever in the area and then the latest snapshot of each (amended 2026-12-27: a claim can move, MV1). The table grows with every save. Compacting it is a post-MVP concern.

## ADR-012: subscribe, notice routing, tags and list_areas

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** Subscriptions must turn domain events into notices. Area-tag subscriptions and per-tag TTLs assumed tags that claims did not have.
- **Decision:**
  - **`subscribe`**:
    - Target is `{claim}`, `{area, tag?}` or `{query, areas?}`. Events are change, expiry, dispute and suspicion (default: all four).
    - `until` defaults to 90 days, with a maximum of one year.
    - The target must be visible. A query is embedded before the transaction.
    - The same recipient and target merge into one subscription: events are joined and `until` is extended.
    - Cancel with `subscribe({cancel: id})`. A parameter, not a new tool. Only the subscriber can cancel.
  - **Routing inside `ctx.emit`**, in the same transaction, to the outbox (ADR-009):
    - Mapping in `shared/subscriptions.ts` (`CATEGORY`).
    - New claims are compared with query subscriptions in `publishCandidate`, which has the vector. Default threshold `subscriptionSimilarity = 0.8`.
    - Notes and translations do not count as new claims.
    - The `SubscriptionStore` port only narrows candidates (`forClaim`, `forArea`, `nearQueries`); the core decides what matches.
  - **Visibility** is checked when subscribing, when enqueuing and again when delivering (`OutboxItem.about`). Notices the recipient can no longer see are dropped.
  - **One notice per recipient and event** inside a use case. Limitation: a role (`role:x`) and a person holding it are different recipients. Merging them needs role resolution in the notifier adapter.
  - **`purgeSubscriptions`** is a new background process.
  - **Tags**:
    - `Claim.tags?: string[]` (lowercase slugs), set in `propose`. A change keeps the old tags unless it brings new ones.
    - Per-tag TTL: the shortest TTL among the claim's tags wins, then `default`.
  - **`list_areas`**:
    - Visible areas under `root` (or all), up to `depth` levels (default 1).
    - Each area shows owner, steward, write level, TTL, official-source flag and counts (active, suspect, open gaps). `includePolicy` adds the full contract.
  - **`validateAreaTree`**: a child area is never less restrictive than its parent in visibility (public < internal < custom audience) or in forbidden data. Adapters call it when loading the configuration.
- **Consequences:**
  - In PostgreSQL, `nearQueries` is a pgvector search over the subscription vectors.
  - `list_areas` counts become one `GROUP BY` query.

## ADR-013: The core is independent of any LLM provider

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** `explore` and `ingest` need a language model. The project is open source and each company will use a different provider, or none.
- **Decision:**
  - The core only knows two ports: `Embedder` and `StructuredLLM.generate({system, prompt, schema, examples})`. Adapters (Anthropic, OpenAI, Bedrock, Ollama…) map them to each provider's structured-output mechanism.
  - **Prompts, output schemas and examples live in the core.** They are domain logic, versioned and tested with the code.
  - **Rules:**
    1. The core validates every LLM output against its schema again. On failure it retries (bounded) and then drops the item. A weak model gives fewer results, never corrupt ones.
    2. The LLM never writes. Everything extracted goes through `propose` (contract, forbidden data, duplicates, owner review).
    3. Deterministic checks after the LLM: generated questions must pass a round trip through `search`, and extracted excerpts must appear literally in the document.
    4. Degraded mode without an LLM: `ingest` with `pre_extracted`, and the signal-based parts of `explore`.
    5. Every vector records the embedding model that produced it. A model change requires reindexing, and the core detects mixed models.
  - Tests use a `ScriptedLLM` with fixed answers, including invalid output, hallucinations and timeouts.
- **Consequences:** No provider SDK is a dependency of the core. Prompt quality is measured with tests, not assumed.

## ADR-014: explore

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** `explore` returns questions instead of claims. It solves the cold start: people do not know what to ask, and owners do not know what is missing.
- **Decision:**
  - **`answerable`**:
    - Active claims ranked by recent use (half-life 14 days) plus 0.5 × direct dependents.
    - The LLM writes the inverse question (`prompts/inverse-questions.ts`, one batched call).
    - **Round trip:** the question must return its claim in the top 3 of `retrieve`. `retrieve` is search without a usage record, so `explore` does not pollute the query log.
    - **Questions are cached per claim version** (`QuestionCache` port). A new version regenerates them.
    - Without a model the mode returns what it has, with `degraded: true`.
  - **`likely_gaps`**, deterministic signals only in the MVP:
    - Failed searches of the last 30 days, grouped by meaning. The most repeated wording is the question.
    - Expired and suspect claims ("Is this still valid…?").
    - Low density (fewer than half the median of active claims) is added to the reason.
    - Results are saved as **predicted gaps**, deduplicated against existing gaps. `report_gap` promotes them when someone asks.
  - **`popular`**: real gaps by number of requesters, plus questions of the last 30 days grouped by meaning (decayed count). A group already represented by a gap is dropped.
  - **`for_me`**: the three modes limited to the areas where the actor is owner or steward (all visible areas otherwise), interleaved, and ranked by similarity to `context` when given. It never writes predicted gaps.
  - `UsageEntry.vector` stores the question vector computed by `search`, so grouping needs no new embeddings.
- **Post-MVP:** vault coverage and role templates as `likely_gaps` signals. Both need topic extraction with the LLM and role profiles.
- **Consequences:** In PostgreSQL the grouping can move to SQL (pgvector) once the query log is large.

## ADR-015: ingest

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** `ingest` turns documents into knowledge. It is the riskiest tool: a model reads the document, and mistakes would enter the network in bulk.
- **Decision:**
  - **Asynchronous job:**
    - `ingest` validates, stores the file in the vault and creates an `ImportJob`. It returns `{jobId}`.
    - The background process `runImports` reads the document (`DocumentReader` port), segments it (core, by section and paragraph, at most `segmentChars`) and processes one segment at a time.
    - Progress is saved after each segment, so a failed run resumes where it stopped. After `maxImportAttempts` failed runs the job is `failed`.
    - No model call holds a lock (ADR-009). Without a file, the location is fetched (`SourceFetcher`).
  - **Extraction:**
    - Prompt `extract-claims/1`, with similar examples from the area guide and the explicit context.
    - **Deterministic check:** the excerpt must appear literally in the segment (case and whitespace ignored). Otherwise the claim is dropped as a hallucination.
    - **Second check by the model** (`verify-claims/1`) only when the target area is protected. Anything not confirmed is dropped.
  - **Reconciliation**, by similarity with the active claims of the target area:
    - ≥ `duplicateThreshold` (0.9): skipped and counted.
    - ≥ `updateThreshold` (0.75): proposed as a `change` of that claim.
    - Below that: `new`.
    - The model may move a claim to another area with a justification: `deviated`.
  - **Nothing imported is published directly.**
    - Every candidate goes through `propose` with internal options: `forceReview`, `silent`, origin `ingest` or `local`, and the document's vault copy and fingerprint. So contract, forbidden data and visibility apply as for manual proposals.
    - Proposals carry `import: {job, batch, risk, reconciliation}`. Review order: deviated, then updates, then new. Batches of `importBatchSize` (50).
    - Each touched area's owner and the requester get one summary notice.
  - **Re-import:** claims from the same location with another document fingerprint become suspect (`source_changed`), with cascade. Renewal clears it.
  - **`effectiveDate`:** the claims are published as `historical`.
  - **`linkTo`:** `Claim.pendingLinks` become `depends_on` edges when the claim is published.
  - **`pre_extracted`:** the client sends claims with excerpt fingerprints, which are checked. No model is called and the origin is `local`.
  - **`extract: false`:** the file is only kept, if the area's retention rules accept its type.
- **Post-MVP:**
  - `continuous` mode (connectors and source watchers).
  - Natural-language `context` (needs an entity registry).
  - Extraction of drafts.
  - Detection of contradictions by the model.
- **Known limitation:** a segment interrupted halfway is extracted again on resume. Proposals are idempotent by `job:segment:index`. If the model splits the text differently the second time, the owner may see near-duplicates in the same batch.

## ADR-016: npm workspaces

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** The PostgreSQL adapters and the MCP server are separate packages that depend on the core. The core must keep no infrastructure dependencies (ADR-002).
- **Decision:**
  - The repository folder is an npm workspaces root with packages under `packages/*`.
  - The core is `packages/core` (`@tejente/core`): `src`, `test` and `tsconfig.json`. Paths in earlier ADRs (`ports.ts`, `test/…`) are relative to it.
  - `GLOSSARY.md` and `DECISIONS.md` stay at the root: they apply to every package.
  - `npm run typecheck` and `npm test` at the root run every package.
- **Consequences:** Adapters declare their drivers in their own `package.json`, so the core cannot import them by accident.

## ADR-017: Decide inside the lock

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** Several use cases read before locking and wrote on that basis. The in-memory tests run one request at a time, so it did not show; with PostgreSQL, requests overlap. `link` could create a cycle, a dispute could be resolved twice or lose evidence, and `close_gap` could lose requesters.
- **Decision:**
  - **Rule:** reads before the transaction are only for validation and for choosing which locks to take. Whatever a write depends on is read again with `tx` inside the lock.
  - `link` checks cycles inside the lock. `depends_on` links and `merge` also take the **graph lock** (`_graph`), because a cycle can cross areas that no single write locks.
  - Dispute resolution and `close_gap` re-read their target and check its state inside the lock.
  - `propose` with `resolvesGap` also locks the area of the gap, and checks that it is still open.
  - `test/concurrency.test.ts` reproduces each race by running a second request between the reads and the locks.
  - **Requirement for adapters:** `get` and `list` with `tx` on claims, gaps and disputes lock the rows they return. Some writes update a gap of another area (`GapResolved`, `GapReopened`) without holding that area's lock.
- **Consequences:** No port changes. `depends_on` links and merges run one at a time.

## ADR-018: `merge` never creates a cycle

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** `merge` re-points the edges of the merged claim to the survivor. With `A → C → B`, merging A into B left `B → C → B`, against invariant 8. It needed no concurrency.
- **Decision:**
  - `merge` is refused with `cycle` when a `depends_on` path joins both claims, in either direction, through a third claim. Checked inside the lock, under the graph lock (ADR-017).
  - A direct link between them does not block: it disappears with the merge.
  - The error shows the path. Claims the actor cannot see appear as `(hidden)`.
- **Consequences:** No tool removes a link yet, so the owner can only give up that merge (see the review list).

## ADR-019: Embedding model recorded with every vector

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** ADR-013 (rule 5) requires it. Similarities between vectors of different models are meaningless, and nothing would fail visibly.
- **Decision:**
  - `Embedder.model` names the model and its version. An adapter must change it whenever the vectors change.
  - It is stored with every vector: `VectorIndex` entries, `Gap.vectorModel`, query subscriptions and `UsageEntry.vectorModel`.
  - `checkEmbeddingModel` (new `VectorIndex.models()`) fails with `mixed_embedding_models` if the index holds another model. **Hosts call it at startup and do not serve if it fails.**
  - Rejected alternative: start with lexical search only. Quality would drop without anyone noticing.
  - Outside the index, vectors of another model are ignored: query subscriptions do not fire and `explore` does not group those questions. Subscribing again refreshes the vector.
- **Consequences:** Changing the model needs a reindexing tool, which does not exist yet (see the review list).

## ADR-020: PostgreSQL adapters, base and contract tests

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - Package `packages/adapters-pg`, with the `pg` driver, plain SQL migrations and no ORM. The core exports its sources (`@tejente/core/*`).
  - A core `Tx` wraps a pooled client. Transactions are READ COMMITTED. A COMMIT that Postgres turns into a rollback is an error.
  - Area locks are `pg_advisory_xact_lock(hashtextextended(area, seed))`, taken in key order.
  - Migrations run once, under their own advisory lock. The vector size is fixed when the database is created (up to 2000, the HNSW limit).
  - JSON keeps dates as `{"$date": iso}`.
  - **Idempotency:** `save` inside a transaction fails with `duplicate_request` if the key exists, so a concurrent duplicate rolls back. Without a transaction the first result stays. The in-memory adapter does the same.
  - **Contract tests** live in the core (`src/testing/contracts/`) and run against both adapter sets. PostgreSQL runs in Testcontainers (`pgvector/pgvector:pg17`), so `npm test` needs Docker.
  - `strictTx` (tests) fails any query made without `tx` inside a transaction.
- **Consequences:** `AreaRegistry`, `AccessControl`, vault, notifier, embeddings and the LLM are not part of this package.

## ADR-021: PostgreSQL stores

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - Each row holds the whole object in `data` (jsonb) plus the columns used to filter. `seq` keeps insertion order, which `list` returns.
  - `get`, `getMany` and `list` with `tx` on claims, gaps, disputes and import jobs lock the rows (`FOR UPDATE`, ADR-017).
  - `claim_states` has an `area` column. It only narrows `listAt` to the claims that were ever in the area; the latest snapshot of each says where it was (amended 2026-12-27: a claim can move, MV1).
  - Query subscriptions are matched by exact scan: there are few, and every one above the threshold is needed.
  - `UsageLog` and `QuestionCache` write outside transactions.
  - `AreaGuideStore.similar` returns the most recent examples, like the in-memory adapter.
- **Consequences:** Changing a stored object needs no migration unless a filter column changes.

## ADR-022: Graph and search in PostgreSQL

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - **Graph:** `walk` is a breadth-first search with one query per level, which gives exactly the same nodes and `via` edges as the in-memory adapter. `hasPath` is a recursive query. This replaces the single `WITH RECURSIVE` walk of ADR-001.
  - **Vectors:** HNSW with cosine distance. Score = cosine similarity. `hnsw.iterative_scan = strict_order`, so filtered searches still return `k` hits (needs pgvector 0.8). *(2026-12-27)* The search sets it with `SET LOCAL` in its own transaction, no longer when the connection opens: a pooler in transaction mode (ADR-075) could run a search on a connection that never got it, and it came back short with no error.
  - **Words:** any word of the query matches whole words; score = how many. Case, accents and punctuation are ignored (`unaccent` and the `simple` configuration). The in-memory adapter now does the same instead of matching substrings.
  - `IndexFilter.states`, `scope` and `visibleTo` are ignored by both adapters: the core filters on the loaded claims.
- **Consequences:** `pg_trgm`, in the first plan, is not used yet (see the review list).

## ADR-023: Verifying the PostgreSQL adapters

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - **Scenarios** (`testing/contracts/scenarios.ts`): complete flows through the use cases, on both adapter sets, with `strictTx` on PostgreSQL.
  - **Concurrency** (PostgreSQL only): requests that really overlap, on separate connections. Row locks have their own test, with writers of two areas.
  - The 139 core tests keep running on the in-memory adapters only: they read the in-memory state directly.
- **Consequences:** A concurrent duplicate of a request can answer `duplicate_request`; the caller (the MCP server) retries and gets the stored result.

## ADR-024: MCP server, identity, configuration and read tools

- **Date:** 2026-12-10
- **Status:** Accepted
- **Decision:**
  - Package `packages/mcp-server`, with the official SDK (`@modelcontextprotocol/server` 2) and `zod`. It runs with `tsx`.
  - **Transport:** Streamable HTTP, on `127.0.0.1` by default, with Host and Origin checks. `stdio` for development.
  - **Identity:** one bearer token per actor; the configuration file keeps only its SHA-256. The actor never comes from the tool input. Assistants get their own agent actor, so they decide only by delegation.
  - **Configuration:** areas, actors and policies in a JSON file, validated at startup. A child area inherits its parent's effective policy.
  - **Permissions:** both the area's visibility and the claim's must allow reading. `public` and `internal` are open to every known actor; any other audience is a role.
  - **Embeddings (OpenRouter):** `TEJENTE_EMBEDDING_MODEL` (default `baai/bge-m3`), zero-data-retention providers unless `TEJENTE_OPENROUTER_ZDR=false`, vectors normalized. The vector size is found with a probe call.
  - **Language model:** `TEJENTE_LLM_MODEL` (default `anthropic/claude-haiku-5.5`; empty turns it off). Used from the next part on.
  - Tools of this part: `list_areas`, `search`, `trace`, `history`. Business errors keep their code; internal errors hide their details.
  - `DEFAULT_CONFIG` moves to the core, so tests and server share the thresholds.
- **Not yet:** write tools, `to_review`, `explore`, `ingest`, vault (`history` has no `openSource`), notices and background processes.

## ADR-025: Write tools, `to_review` and visibility on writes

- **Date:** 2026-12-10
- **Status:** Accepted
- **Context:** No tool showed an owner what was pending. Exposing the writes over MCP also showed that they revealed things: `propose` reported hidden claims as possible duplicates (a dry run could probe their content), and `report_gap` returned the area and owner of areas the actor could not see.
- **Decision:**
  - Tools `propose`, `link`, `dispute`, `report_gap`, `subscribe` and `decide`. Inputs are closed schemas: no actor, no internal options. `propose` takes no file yet.
  - `requestId` is mandatory. The server prefixes it with the actor, so nobody reads another's stored result by reusing an id. On `duplicate_request` it retries once and returns that result.
  - `explore` gets the mode `to_review`: proposals, open disputes and open gaps of the areas where the actor can decide. It is the only mode served until the next part.
  - **Visibility on writes** (core): an area the actor cannot see is `area_not_found` for `propose`, `ingest` and `report_gap`; hidden claims are never reported as duplicates nor used to assign a gap; `report_gap` omits an area the actor cannot see.
  - Forbidden data: `email`, `phone`, `national_id` or `/a pattern/`. An unknown name stops the server at startup.
- **Not yet:** notices stay in the outbox until `deliverNotices` runs (next part).

## ADR-026: Language model, documents, notices and background processes

- **Date:** 2026-12-11
- **Status:** Accepted
- **Decision:**
  - **Model:** OpenRouter chat completions. The schema goes as `response_format` and in the instructions, since providers enforce it unevenly; the core validates anyway. Without a model (`TEJENTE_LLM_MODEL=`), `explore` degrades and `ingest` takes only pre-extracted claims or files to keep.
  - **Vault:** files on disk, AES-256-GCM, one key per file wrapped by `TEJENTE_VAULT_KEY`. Content-addressed; retention is never shortened. **Losing the key loses every file.**
  - **Documents:** text and Markdown in base64, at most 10 MB. The server opens no path and no URL.
  - **Tools:** `ingest`, every mode of `explore`, `history` with `openSource`, and attachments in `propose`. All 12 tools are served.
  - **Notices:** to `TEJENTE_WEBHOOK_URL`, or to the log. Only summaries and event names, never event data.
  - **Background processes:** two loops inside the server (maintenance, imports) every `TEJENTE_JOBS_INTERVAL` seconds (default 60, 0 = off), each under a PostgreSQL advisory lock so one instance runs it.
  - **Visibility in imports** (core): reconciliation ignores claims the importer cannot see, a changed source only flags visible ones, and the model is not offered hidden areas.
- **Not verified:** the OpenRouter adapters have only run against fake answers.

## ADR-027: Texts are embedded as questions or as content

- **Date:** 2026-12-11
- **Status:** Accepted
- **Context:** Some embedding models encode a question and the content that answers it differently. Perplexity's refuse a request that does not say which one it is.
- **Decision:**
  - `Embedder.embed(texts, input)` takes `"query"` (searches, reported gaps, subscribed queries, `explore`) or `"document"` (claims). It is required, so no caller forgets it.
  - The OpenRouter adapter sends it as `input_type` with every request.
- **Consequences:** Similarities between questions and claims now compare two encodings, so the thresholds need calibrating per model. Gaps and queries are compared with each other as questions.
- **Not verified:** only against fake answers; whether every model accepts `input_type` is unknown.

## ADR-028: Calibrated thresholds, and near copies with other figures

- **Date:** 2026-12-11
- **Status:** Accepted
- **Context:** A run with real models showed two faults. The thresholds had only seen the test embedder: with `mistral-embed`, unrelated texts score about 0.8, so any question counted as answered and an import proposed unrelated statements as changes. And with every model tried, an updated statement ("30 days" for "60 days") scores above the duplicate threshold, so an import dropped it as a duplicate.
- **Decision:**
  - An import skips a statement only if a similar active claim also has the same **facts**: the same numbers and negations (`domain/facts.ts`). Otherwise it is proposed as a change.
  - The default embedding model is `perplexity/pplx-embed-v1-0.6b`, the one that best separated answered from unanswered questions.
  - The server sets its own thresholds, measured with that model; each can be overridden (`TEJENTE_ANSWER_THRESHOLD`, …). With another model and no override it warns at startup. The core keeps its own defaults for the test embedder.
  - `npm run calibrate` measures the similarities, and `scripts/smoke-test.mjs` runs the whole cycle against a test server.
  - `extract-claims/2` asks for statements in the language of the document: the model had translated one.
- **Limits:** the sample is small (a dozen Spanish sentences). Facts written as words ("sixty" for "60") are proposed as a change, which the owner can reject. At `gapSimilarity` 0.8 some rewordings of a question open a second gap.

## ADR-029: Same question by its words, and questions answered since

- **Date:** 2026-12-11
- **Status:** Accepted
- **Context:** Two faults seen with the local server and real embeddings. A question about the thermal conductivity of mineral wool joined a predicted gap about its thickness, so it was lost: same subject, similarity above `gapSimilarity` (0.8). And a failed search stayed in `likely_gaps` after a claim answering it was published.
- **Decision:**
  - Two questions are the same only if they are similar enough **and** have the same content words (`domain/same-question.ts`): accents, plurals, word order and framing words ("which", "do we use") ignored; same figures and negations. It applies to `report_gap`, to predicted gaps and to the grouping in `likely_gaps` and `popular`.
  - `gapSimilarity` stays at 0.8, now as a first filter. A higher value would not separate the two cases and would split more rewordings.
  - `likely_gaps` drops a failed search that an active claim the explorer can see now answers, by the measure `search` uses (`answerThreshold`).
  - `to_review` keeps real gaps and adds `possibleAnswer` (that claim). It is a hint, not a filter: someone asked, often because the closest claim did not answer, and similarity cannot tell thickness from conductivity. Predicted gaps never appear there.
- **Why not the language model:** it would join synonyms, but `report_gap` would then call it on every near match and still need this rule without a model. A duplicate gap can be closed; a question merged into another is lost.
- **Limits:**
  - Rewordings with synonyms ("thickness" / "how thick") open a second gap and split `count`. Of the four reworded pairs in `scripts/calibrate.ts`, only one joins.
  - Gaps already joined wrongly stay as they are; the wording of the lost question is in the `GapPromoted` or `GapRepeated` event.
  - A gap with `possibleAnswer` stays open until the owner closes it or approves a proposal with `resolvesGap`; no closing reason means "already answered".
- **Not verified:** with real embeddings. The tests lower the thresholds to give the test embedder the same collision.

## ADR-030: Elixir/OTP umbrella built with elixir-hexagonal-ddd

- **Date:** 2026-12-11
- **Status:** Accepted (2026-12-11)
- **Supersedes:** ADR-001 (language), ADR-016 (npm workspaces), ADR-020 (adapter packaging, `pg` driver, Testcontainers). **Amends:** ADR-002, ADR-004, ADR-021…024, ADR-026.
- **Context:** ADR-001 named the triggers to move the process layer to Elixir (live timers, federation, a reactive review UI). The network now has to serve several tenants (ADR-031), a LiveView web and MCP from one runtime.
- **Decision:**
  - Elixir 1.20 / OTP 27 + PostgreSQL 17 with pgvector and pg_trgm. Ecto for persistence.
  - An umbrella generated and verified with the `elixir-hexagonal-ddd` skill: `shared`, `event_bus`, contexts `knowledge`, `networks`, `accounts` (each with `*_contracts`), and `tejente_web` (LiveView + MCP). Layers enforced with `boundary`; `scripts/verify.sh` defines done.
  - **One `knowledge` context** for claims, graph, disputes, gaps, subscriptions, ingest, search and history: cascades and the graph lock need one transaction across all of them (ADR-005, ADR-017). Modules inside it follow `<module>/{domain,application,infrastructure}`.
  - **Locks** stay as ADR-005/017: `pg_advisory_xact_lock` inside the Ecto transaction, keys sorted, plus the graph lock; re-read inside the lock. No GenServer per area: cascades lock several areas at once and advisory locks work across nodes.
  - **Domain events**: the framework outbox (`knowledge.domain_events`) carries integration events, written by `Shared.UseCase.commit/3` in the same transaction. The temporal projection and the readable history keep their own domain tables (`events`, `claim_states`, ADR-011).
  - **Notices** (ADR-009) keep their own outbox table and the `deliver_notices` process, so one digest per recipient stays exact.
  - **Tests:** use cases run on in-memory adapters, as in the TS core (ADR-002, ADR-023); the store contract suite and the scenarios run on in-memory and on Ecto; concurrency and row-lock tests only on PostgreSQL with the SQL sandbox. Test doubles for LLM, embedder, vault, notifier, document reader, fetcher and clock.
  - **Live updates:** Phoenix.PubSub broadcasts committed events after the outbox commits; it never replaces the outbox.
  - **MCP:** the framework MCP Plug in the web app, extended per network (`/n/:network/mcp`), same 12 tools, names and schemas as `packages/mcp-server`. The Events extension is one module fed by PubSub.
  - Prompts move unchanged, byte for byte.
- **Consequences:** One runtime for core, background processes, web and MCP. The TS suite (332 tests) stays the executable specification until parity (`docs/PARITY.md`). The skill gains two gaps to fix upstream (scheduler, CI location; see `MIGRATION-NOTES.md`).

## ADR-031: Several networks per instance

- **Date:** 2026-12-11
- **Status:** Accepted (2026-12-11)
- **Context:** The TS core serves one network from a configuration file. A hosted instance must serve several organizations with no possible leak between them.
- **Decision:**
  - `Network` aggregate in the `networks` context: `active` · `suspended` · `deleted`. Use cases `create_network`, `suspend_network`, `resume_network`, `export_network`, `delete_network`, instance admin only.
  - Every tenant table has `network_id`, part of every key and unique index. Ids are unique per network: `acme/sales` and `globex/sales` are different areas.
  - `Context` always carries `network_id`; no store function works without it.
  - Three barriers, each with its own test: (1) the required context; (2) a `prepare_query/3` guard that raises on a tenant-table query without a `network_id` filter (explicit opt-out for instance admin queries only); (3) Row Level Security on every tenant table, `SET LOCAL app.network_id` at the start of every transaction, runtime DB role without `BYPASSRLS` (migrations run as owner).
  - Advisory lock key = 64-bit hash of `{network_id, area_id}`; the graph lock is per network.
  - Per-network configuration: areas and policies, TTLs, thresholds, LLM provider/model/key, vault prefix and encryption key, quotas. One embedding model per instance (ADR-019).
  - A reference to an object of another network is `not_found`, never `forbidden`.
  - Suspended network: reads allowed, writes rejected, no scheduled runs. Deleting removes every row and vault file.
  - Scheduled processes fan out one run per active network; a failure in one network never stops the others.
  - PubSub topics and MCP endpoints are prefixed by network.
- **Consequences:** Every ported TS test runs inside a fixture network `acme`; isolation tests use a second network `globex` with the same ids. HNSW search under a `network_id` filter needs `hnsw.iterative_scan` and a recall test with unbalanced networks.

## ADR-032: Identity through the framework accounts context

- **Date:** 2026-12-11
- **Status:** Accepted (2026-12-11)
- **Supersedes:** the identity part of ADR-024 (tokens in the configuration file).
- **Context:** ADR-024 kept one bearer token per actor in a file: no expiry, no rotation, no web log-in. The framework generator `auth` provides users, sessions, framework roles, permissions and API keys for agents.
- **Decision:**
  - `accounts` (framework) owns users, passwords, sessions and API keys. It knows nothing of claims or areas.
  - `networks` owns **memberships**: `(user, network)` → domain actor id, kind (`person` or `agent`) and **domain roles** (`role:site-manager`…). Owners stay roles, never persons (glossary).
  - Two layers of authorization, both kept: framework permissions (`knowledge.claim.propose`, …) guard each use case; the domain rules of the write policy (owner, steward, level, delegation, visibility) stay in the domain, unchanged.
  - An API key acts as an **agent** actor on behalf of its owner in one network (key scoped to a network); agents decide only by delegation (ADR-024 rule kept).
  - The instance admin is a framework role outside every network and has no membership, so it cannot read claims.
  - `network.json` becomes a seed/import format for a network's areas, policies and memberships.
- **Consequences:** The TS `config.test.ts` checks of actors and tokens map to membership and API key validation. Web log-in uses the framework pages; the `Acceso` mock-up adds a network picker.
- **Amendment (2026-12-12, area and member administration):**
  - A membership has an `admin` flag: the **network admin** manages the areas and members of its own network (not its life cycle, which stays with the instance admin) and **does not read claims by being admin**. It is read from the membership, never from the caller's word, and only for a user session (an API key never carries it). A network never loses its last admin.
  - Members join by **invitation link** (single use, 7 days, token shown once, SHA-256 stored), e-mailed through Resend; an account alone gives access to nothing. (Registration was left open then; AUTH11 closed it on 2026-12-16, and ADR-121 lets an instance open it.) Accounts are never looked up by e-mail.
  - The id of a retired area and the actor name of a removed member are **reserved for ever** in that network, so history and events never point at something else.
  - Retiring an area is two-phase and asynchronous (request event, the core's confirmation or rejection) with a `retiring` state that blocks writes meanwhile.
- **Amendment (2026-12-12, ADR-034):** an API key is **scoped to one network** (`api_keys.network_id`); it acts as its owner's member in that network, capped by its permissions. Agent identity with its own membership and delegation is still a later phase.
- **Amendment (2026-12-23, SPRINT-100, a platform account is never a member):** "the instance admin has no membership" is now enforced, for every platform role (`instance_admin`, `admin`, `operator`) and both ways: joining a network refuses an account with a role, and granting a role refuses a member of a network that is not deleted. Whoever needs both uses two accounts. `networks` and `accounts` still do not call each other: each has a port that the web implements with a use case of the other. Because the two writes live in different transactions and repos, both sides first take the same PostgreSQL advisory lock of the account (`Tejente.EventBus.AccountLock`, a transaction lock, READ COMMITTED) and hold it until they commit, so the second one sees what the first did. **The lock only works while both contexts share one database**; splitting them needs another way to serialize the two writes. Behaviour changes: the start and `make_instance_admin/1` no longer promote an account that is a member; `default_roles` must be empty. Nothing is migrated: no account held both.
- **Amendment (2026-12-23, SPRINT-105, ADR-113):** the instance account does not enter or manage networks: of their people it only invites the first administrator, and it resets no password.

## ADR-033: Periodic processes without Oban

- **Date:** 2026-12-11
- **Status:** Accepted (2026-12-11)
- **Context:** Five processes must run periodically: deliver notices, expire claims, escalate disputes, purge subscriptions, run imports (ADR-009, ADR-010, ADR-012, ADR-015). The framework forbids Oban and has no scheduler.
- **Decision:**
  - `Knowledge.Shared.Infrastructure.Scheduler`: one supervised GenServer per process, ticking with `Process.send_after` (interval per process, configurable, 0 = off).
  - Each tick takes an advisory lock for that process inside a transaction (`pg_try_advisory_xact_lock`, SPRINT-051: no session state, for a pooler in transaction mode); a node that does not get it skips the tick, so one node runs each process at a time (same rule as ADR-026). That transaction writes nothing: the tasks commit on their own.
  - The tick lists active networks and runs the plain use case once per network, each in its own task with its own `Context`; a crash in one network is logged and the others continue.
  - The use cases stay as in TS: re-runnable, each item re-checked in its own transaction. No logic in the scheduler.
  - Telemetry span per process and network.
- **Consequences:** No new dependency. `background.test.ts` runs against the use cases (A3) and again through the scheduler (B4), plus the tenancy tests `t-sched-*`.

## ADR-034: Knowledge capabilities at the delivery edge and network-scoped API keys

- **Date:** 2026-12-12
- **Status:** Accepted (2026-12-12)
- **Amends:** ADR-032 (identity): an API key is scoped to one network. It does not yet
  give the key an agent actor of its own; the key acts as its owner's member in that
  network, capped by its permissions.
- **Context:** The framework permission check lived only in `networks` and `accounts`.
  `knowledge` use cases took the domain actor and enforced visibility, ownership and
  delegations, but an API key could call every knowledge tool: its permission subset
  was never consulted, and the key worked on every network where its owner was a
  member. ADR-032 already said "key scoped to a network"; the implementation had not
  followed it.
- **Decision:**
  - Declare `knowledge.area.read`, `knowledge.claim.read`, `knowledge.claim.audit`,
    `knowledge.claim.explore`, `knowledge.claim.propose`, `knowledge.claim.decide`,
    `knowledge.claim.dispute`, `knowledge.claim.ingest`, `knowledge.claim.subscribe`,
    `knowledge.gap.report` and `knowledge.graph.link` in
    `Knowledge.Shared.Application.Permissions`.
  - Every authenticated user holds them **implicitly**
    (`config :accounts, Accounts.Authorization, implicit_permissions`). The real gate
    remains the network membership plus the domain rules; the implicit list is a
    delegation ceiling, not an entitlement per network. No role or backfill is needed.
  - An API key carries a subset of that ceiling. `FindActorByApiKey` caps it by the
    owner's current roles and implicit capabilities; `CreateApiKey` refuses what the
    actor does not hold and never internal permissions.
  - Enforce at the delivery edge: `TejenteWeb.Net.run/4` and `write/4` for
    the web, `Mcp.ToolKit.call/4` for the tools, `Mcp.Events.authorize/3` for event
    subscriptions. The knowledge use cases keep their domain rules; `networks` and
    `accounts` keep `Shared.Authorization` in the use case.
  - The key belongs to **one network** (`api_keys.network_id`). The web creates and
    lists keys inside `/n/:network/settings/api-keys`; the MCP endpoint refuses a key
    of another network with 403, even if its owner is a member there. A key created
    before this decision keeps `NULL` and is refused at the MCP edge until recreated.
  - The API key screen offers `Lectura`, `Escritura` and `Personalizado`; `decide` is
    opt-in and `audit` is only custom. The key stores the expanded list, never the
    profile name; the screen derives the label.
  - `tools/list` still lists every tool: a call without the capability is a tool error
    `forbidden`. Filtering the list needs a Phantom hook and is phase 2.
- **Consequences:** A leaked key no longer exposes every network of its owner, and an
  agent key cannot use capabilities its owner did not delegate. Agent identity with its
  own membership and delegation remains a later phase; until then a key with `decide`
  decides as its owner where the domain allows it, and the key id is logged on refusal.

## ADR-035: Network administration through MCP

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Amends:** ADR-032 (the network admin was "a user session, never an API key") and
  ADR-034 (the capability list and the key profiles).
- **Context:** The network admin manages areas and members from the web (ADR-032,
  AR1…AR7, MB2/MB3), but the MCP endpoint only had the twelve knowledge tools. Seeding
  and maintaining a network from an agent (CI, a script, an assistant) was impossible:
  `NetworkAdmin.authorize/3` accepted `:user` only, on purpose. An operator with the
  admin flag now needs the same power from a key, without the key ever becoming an
  admin of its own.
- **Decision:**
  - Declare `networks.area.manage` (`Networks.Settings.Application.Permissions`) and
    `networks.member.manage` (`Networks.Memberships.Application.Permissions`). Both are
    implicit for every authenticated user, so a key may carry them; they are never in
    the `Lectura` or `Escritura` presets, only in `Personalizado` (group "Red"). The
    capability is a ceiling: it lets a key **try**, it grants nothing by itself.
  - `NetworkAdmin.authorize/3` accepts `:agent` and resolves the **principal**
    (`Actor.principal_id/1`) on every call. The `admin` flag is never stored on the key
    and is never returned as the key's own: taking it away from the owner refuses the
    key's next call, and the events keep naming the owner's actor.
  - Two tools, `manage_areas` (`list` · `create` · `update` · `retire`) and
    `manage_members` (`list` · `invite` · `update` · `remove` · `revoke` · `resend` ·
    `grant_role` · `revoke_role`), as thin adapters over the existing `networks` use
    cases. `grant_role` and `revoke_role` add or take away roles from the list read
    **inside the membership lock**, so two admins granting at once do not lose each
    other's change; `update` with `roles` still replaces the list. They are additive to
    the twelve: nothing of the existing schemas changes.
  - `manage_areas list` reads `networks.settings`, not the core's `list_areas`, because a
    writer needs what the core does not keep: the settings `version` (optimistic lock),
    the transient `retiring` status and the ids retired for ever. `update` merges the
    `policy` it receives over the current one, as the areas screen does; omitting a key
    changes nothing and a `null` removes it.
  - No `requestId`: `networks` owns no idempotency store. Concurrency is the settings
    `version`; a repeated `create` is refused with `duplicate_id`, never duplicated.
  - Destructive actions repeat the guards of the screens: `retire` needs
    `confirm = areaId`, `remove` needs `confirm = actorId`, the last admin cannot be
    demoted or removed, and an area with sub-areas or content is refused or reopened
    with its counts.
  - A suspended network is read-only for these tools (`list` works, writes are
    `network_suspended`), as ADR-031 already says for every other write.
  - Inviting returns the link **once** (the token is never in an event or the log) and
    sends the e-mail when mail is configured; `mail` says `sent`, `unavailable` or
    `failed`. A member listing never includes user ids or token hashes.
  - The life cycle of the network (create, suspend, resume, delete) stays with the
    instance admin and outside MCP: administering a network is not governing it.
  - Every refusal and every write is logged at the edge with the key id, the principal,
    the action and the network. A key without the capability is refused before the
    domain (`forbidden`), as in ADR-034.
  - This is an **Elixir-only** addition: the TypeScript reference has no admin tools.
    `PARITY.md` records the deviation instead of pretending a twin.
- **Consequences:** A key of an admin can seed and maintain a network end to end, and a
  key of anyone else who holds the capability still gets `forbidden` from the membership
  check. A leaked admin key does not read claims it could not read before, and revoking
  the owner's `admin` or the key itself closes it. The API key screen gains the "Red"
  group; `tools/list` keeps listing every tool (a call without the capability is a tool
  error). Two capabilities more in `implicit_permissions` mean every authenticated user
  can create such a key, but only to be refused by the domain; if that ever proves too
  loose, the next step is resolving the two capabilities from the membership when the
  actor is built, which today would cross the `accounts` → `networks` boundary.

## ADR-036: Predicted gaps come from unanswered use, not from similarity

- **Date:** 2026-12-12
- **Status:** Accepted (2026-12-12)
- **Context:** `search` and `explore` knew one signal, `answered`: the top active claim
  reached `answerThreshold` in vector similarity. `explore likely_gaps` read the negation
  of that signal, so any question whose wording did not resemble a claim counted as a
  missing answer, even when the results already carried the answer. A vague question
  ("what is this for") never resembles anything; a definition phrased as "the network
  exists so that…" does not answer "what is the product for" by cosine. The owner closed
  those gaps as `duplicate` and `likely_gaps` created them again, because `find_similar_gap`
  only matched `open`, `proposed` and `predicted`, and `report_gap` only matched the same
  wording. Two languages of one question were two gaps, since `SameQuestion` compares
  content words.
- **Decision:**
  - **Three outcomes per search**, recorded in the usage log: `answered` (an active result
    reaches `answerThreshold`), `weak` (the best candidate reaches `weakThreshold` without
    reaching `answerThreshold`) and `none` (nothing reaches `weakThreshold`). `answered`
    keeps deciding SE3. `weak` is a redaction signal, not missing knowledge.
  - **Only `none` is a failed search.** A predicted gap needs a repeated failed search:
    `gapMinRepeats` (default 2) entries, or two distinct actors. One vague question is not
    a gap.
  - **Closing a gap leaves memory.** `close_gap` with `duplicate` stores `canonicalGapId`
    (the closest gap among `open`, `proposed`, `resolved` and `closed`); when there is none,
    the closed gap is its own canonical, so a closure always suppresses the prediction.
    `find_similar_gap` sees gaps
    closed as `duplicate` and reports them as `closed_duplicate`; `likely_gaps` then predicts
    nothing and `report_gap` reopens the canonical gap instead of opening a new one.
  - **One question across languages.** `SameQuestion` keeps its word test for the same
    language and, when the content words differ and the languages differ, joins only if the
    vectors reach `sameQuestionSimilarity` (default 0.9) **and** `Facts.same?/2` still holds.
    Zone letters, materials and negations stay apart.
  - `explore likely_gaps` returns a `weakQuestions` list, never persisted and never counted
    as a gap; the owner fixes redaction by adding the canonical wording.
  - This changes the meaning of a predicted gap: it says "nobody answered this", not "this
    did not look like an answer".
- **Consequences:** The owner sees fewer, better gaps and a separate list of weak questions.
  `answerThreshold` stops governing gap creation and keeps governing SE3. No migration:
  `usage_log.data` and `gaps.data` already keep the object. The MCP schemas do not change;
  the canonical gap is inferred. SE3, EX3 and GA2 are restated in `docs/SPEC.md`. This is
  an **Elixir-only** change for now: the TypeScript reference keeps its old behaviour and
  `PARITY.md` records the deviation; porting it to TS is a separate change.

## ADR-037: Inbox administration through MCP

- **Date:** 2026-12-12
- **Status:** Accepted (2026-12-12)
- **Context:** The inbox lives in the web (WB9), and the MCP exposed its contents
  (`explore to_review`) and its actions (`decide`), but an agent could not finish three jobs:
  read the twenty-first item (the list is capped), follow a document it sent (`ingest`
  creates a job, `ListImports` only existed in the web), and close a predicted gap with no
  area (`decide close_gap` answers `gap_unassigned`, which is what happened while reviewing
  ADR-036).
- **Decision:**
  - **`get_claim`** reads one claim, proposal or note by id with the visibility of
    `search`: state, owner, source, pointer, `about`, tags and the notice that explains why
    it is not plainly active. A claim the actor cannot see is `not_found`. Capability
    `knowledge.claim.read`.
  - **`list_imports`** lists the documents sent by the key's actor, newest first, with
    state and counts (`WB10`). Capability `knowledge.claim.ingest`; another actor's imports
    are never listed.
  - **`update_gap`** gives a gap without an area the area it belongs to (`action:
    assign`, `ids`, `area`). It authorizes `close_gap` on the target area, which is
    `context.authorize`'s existing rule for gaps, and emits `GapAssigned`. It creates no
    entity: after assigning, `decide close_gap` works as before. Capability
    `knowledge.claim.decide`.
  - No tool per button: `decide` stays the only door that changes knowledge. No `inbox`
    cursor yet (the list is small) and **no dismissal of a weak question**: it needs an
    entity with an expiry, and today the web keeps it in the session.
  - The write tool takes a `requestId` (MC2) but is not idempotent: `update_gap` moves a gap
    between two values, and repeating it changes nothing.
- **Consequences:** Fourteen knowledge tools become fifteen knowledge tools (seventeen with
  `manage_areas`, `manage_members` and `whoami`). The TypeScript reference has none of them
  and `PARITY.md` records the deviation.

## ADR-038: A predicted gap has an owner, and its owner can dismiss it

- **Date:** 2026-12-12
- **Status:** Accepted (2026-12-12)
- **Context:** ADR-036 turned repeated `none` searches into predicted gaps. A predicted gap
  took an area only when every search of its group had asked for exactly one; an
  unrestricted search left it unassigned. Three things followed: `list_areas` reported
  `openGaps: 0` to an owner with predictions waiting, `explore to_review` (Mi bandeja)
  never listed them, and `decide close_gap` answered `gap_unassigned`, so dismissing a
  suggestion cost an `update_gap` first (ADR-037) — a decision on no knowledge. In the
  web, Mi bandeja showed the weak questions (WB19) and not the predictions.
- **Decision:**
  - **The area of a predicted gap** is the only area its searches asked for; when they
    asked none, the area of the closest claim the latest search of the group returned; when
    there is neither, it stays unassigned. An area assigned by hand with `update_gap` always
    wins over the suggestion, so the owner's word beats the heuristic.
  - **`list_areas` counts `predicted_gaps`** beside `open_gaps`: an owner sees the
    predictions waiting in the area without calling `explore`.
  - **`to_review` lists the predicted gaps** of the areas the actor can close, newest
    first, and adds `predicted` to `totals`; the nav counter sums the totals, so it follows
    them. Only assigned predictions appear: an unassigned one has no owner by
    construction, and showing it to every owner is the noise this ADR removes.
  - **`close_gap` on a predicted gap with no area** is allowed to an owner of any area. A
    prediction belongs to no one yet and dismissing a suggestion does not change knowledge;
    a real gap with no area still answers `gap_unassigned` and `update_gap` comes first.
    The closure locks `_unassigned`, as the prediction did.
  - **Mi bandeja shows them** in their own section, with **Descartar** closing the gap as
    `duplicate`: that is the closure that leaves memory (ADR-036), so the question is not
    predicted again. A dismissal is recorded in the gap's history as any decision.
  - **A persisted prediction takes the suggested area.** When `likely_gaps` rebuilds a gap
    stored without an area, it writes the one its searches suggest (with `GapAssigned`), so
    `list_areas` counts it and `to_review` lists it. Predictions made before this rule are
    assigned on their next rebuild, not by a migration.
- **Consequences:** An owner now sees predictions where they decide and closes one in a
  single call, without `update_gap`. Predictions made before this release stay unassigned
  and out of every inbox until `update_gap` assigns them or a later `likely_gaps` rebuild
  finds results for them. No migration and no new tool: `list_areas` and `to_review` grow a
  key, and `update_gap` keeps its job of overriding the suggestion. The TypeScript reference
  keeps its behaviour; `PARITY.md` records the deviation.

## ADR-039: A claim is findable by its own phrasings, generated at ingest

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** A claim is indexed once, with the wording its author chose. `search` crosses
  words only through that wording, so a question that means the same but is phrased
  differently lands in `weak` (ADR-036) and the owner is asked to add the wording by hand,
  one question at a time (WB19). Measured on the `meta` network: the only genuine `weak`
  of the sample was «para qué sirve el producto», whose closest active claim scored 0.40
  against an answer threshold of 0.42 — a wording gap, not a missing claim. The core
  already generates one inverse question per claim version (`explore answerable`, cached
  per version), but stores it for display only. The product promises to be searched in the
  language of the person asking; today that holds between languages, not between registers.
- **Decision:**
  - **Alias rows.** `vector_index` and `lexical_index` grow `claim_id` and `origin`
    (`text | alias`); the primary key stays `(network_id, id)` and a claim owns one `text`
    row plus `claim_id#q<n>` / `claim_id#src` rows. `nearest` and `search` group by
    `claim_id` and keep `MAX(score)`, so an alias never counts twice in the reciprocal
    rank fusion. A new filter `origins` defaults to `[:text]`: only `search` and `Answers`
    read `[:text, :alias]`; `propose`, `run_imports` and `report_gap` keep seeing the
    claim's own wording, so a generated question can never make a proposal look duplicated.
  - **Up to three phrasings per claim, generated at ingest, not at query time.** A document
    that is one segment asks for them **in the extraction call**; a longer document or
    `mode: pre_extracted` gets **one batched call per import batch after classification**.
    The inline path is written so that the phrasings can never fail the extraction: a
    claim whose questions are missing or malformed is imported without them. The phrasings
    are stored on the proposal (`import.questions`) and are **not indexed** yet.
  - **The source excerpt indexes too, as a lexical alias only** (`#src`, truncated): it is
    the vocabulary of the document, not a question, so it is a poor query vector and a
    good word list.
  - **Indexed at approval, never before.** A rejected proposal leaves no alias. At
    publication the accepted phrasings are embedded outside the transaction, filtered by
    the existing round-trip (`search` returns the claim in its top 3) and written as alias
    rows; a new version replaces the previous ones and `remove` deletes them all. A
    scheduler sweep and `scripts/index_aliases.sh` (`mix run`, or `rpc` in a release) cover
    claims that arrive by MCP, web or `pre_extracted`, and act as the safety net when the
    model is unavailable at ingest. The sweep takes `aliasBatch` claims per tick (default
    25: one model call each and a tick is killed at 120 s), records a marker row for a claim
    whose phrasings all fail the round trip so it is not asked again, and retries — without
    writing — the claim whose model call failed. `scripts/replay.sh` replays a question list
    without writing usage: it is the gate that says whether the aliases moved `weak`
    without growing `none`.
  - **The phrasings meet the gaps.** At ingest each phrasing is matched against `open` and
    `predicted` gaps (`gap_similarity`, default 0.8); the proposal carries the suggestion
    («this closes the gap …») and approving it resolves the gap through the `resolvesGap`
    path `propose` already uses.
  - `question_cache` stores a list of phrasings per claim version, not one.
  - **Visible where it matters.** `get_claim` returns `alias_index` (the version, whether it is
    current and the indexed phrasings, or `nil` when the sweep has not run), the claim's page
    shows them, and `list_areas` counts `with_aliases`: the owner can see what search matches a
    claim by and how much of the area is reachable beyond its own wording.
  - No new MCP tool: `get_claim` and the review queue show the phrasings; `search` keeps
    its schema and its response shape.
- **Consequences:** A claim is reachable by its own phrasings and by the words of its
  source at zero LLM cost per query and with no added latency; the LLM cost moves to
  publication, one batched call per import. `answered` rises and `weak` shrinks by design,
  so some predicted gaps stop being predicted (they were wording failures) and the WB19
  panel keeps only the residual. Precision is the risk: a hallucinated phrasing makes a
  wrong claim easier to find, which is contained by the round-trip filter, by the owner
  reviewing the phrasings and by the counters `questions_generated` / `questions_dropped`
  per import. Aliases multiply stored rows by ~4 and must be re-embedded when the
  embedding model changes. This is **Elixir-only**: the TypeScript reference keeps its
  behaviour and `PARITY.md` records the deviation. SE7, ST4, GA8 are added to
  `docs/SPEC.md` and WB10 is amended.

## ADR-040: A pointer tells the agent it is live data

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** A pointer exists so live data is never copied as a claim that is born expired:
  it says where the value lives. `search` and `get_claim` returned its `type` and its
  `pointer`, but nothing stopped an assistant from reading the claim's text («el precio está
  en el ERP») as the answer and reporting it. The text is a location; the value is one hop
  away, behind a tool the agent may or may not have.
- **Decision:** Every pointer result of `search` and of `get_claim` carries `instruction`, in
  English and imperative: «Live data: do not answer with this text. Read <locator> in
  <system> before using or reporting the value.» The `search` and `get_claim` descriptions
  and the MCP server instructions repeat the rule, because the client shows them to the
  model before any result. The `notice` keeps its own job (why a claim is not plainly
  active); the instruction is not a notice and is not meant to be relayed as one.
- **Consequences:** An agent has a machine-readable field and a sentence it can obey; one
  that ignores it fails visibly, because the claim's text says it is a pointer. No new tool,
  no input schema change, no migration. This is **Elixir-only**: the TypeScript reference
  keeps its behaviour and `PARITY.md` records the deviation.

## ADR-041: The network says when it does not know, and the agent must not guess

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** Retrieval always returns `k` results — the closest claims — so `answered: false`
  arrived buried among ten plausible-looking claims and nothing told the caller they were
  noise. Measured on the live network: «¿Cuántos días de vacaciones hay en la empresa?» gave
  `answered: false` and three claims about the network's principles; an assistant could have
  paraphrased them as the answer. The product's oldest promise («a gap is a valid answer»)
  only holds if the caller is told which of the two it got, and told what not to do.
- **Decision:** `search` returns `outcome` (`answered | weak | none`) and, when it does not
  answer, a `guidance` in English and imperative: say it is not known, never present the
  results as the answer, and record the question with `report_gap` if it matters; for a weak
  answer, say it is not confirmed. The `search` description, the `report_gap` description and
  the MCP server instructions repeat the rule, and the server instructions add the frame:
  *ask it anything you do not know, even if you doubt it was written down*.
- **Consequences:** An agent has a machine-readable signal (`outcome`) and a sentence it can
  obey, so the unknown becomes an action (tell the user, open a gap) instead of a bad answer.
  One question does not create a gap by itself (ADR-036): the agent decides to `report_gap`,
  and that gap carries a requester and an owner. No input schema change; `search` grows two
  keys. This is **Elixir-only**: the TypeScript reference keeps its behaviour and `PARITY.md`
  records the deviation.

## ADR-042: An agent can enumerate and administer what it only could search

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** First real use of a network by an outside agent (claims of 2026-12-13 in the
  `producto` area): `list_areas` counts claims, `search` finds them by meaning and `get_claim`
  reads one by id, but nothing lists them, so an area cannot be audited, cleaned or exported.
  Four more requests follow from the same session (subscriptions, duplicates, roles, the
  purpose of an area); each extends this record when it is built.
- **Decision:** `list_claims`, a read-only tool over `ClaimStore.list`, with the visibility of
  `search`, a `total` and an id cursor. It reads under `knowledge.claim.read`: it shows nothing
  `search` could not. Proposals stay in the review queue (`explore to_review`).
- **Consequences:** No schema change. A page costs one read of the area's claims, as
  `list_areas` already does for its counts; if areas grow to thousands of claims, filtering and
  paging move into the store. **Elixir-only**, recorded in `PARITY.md`.
- **Update:** `list_subscriptions` is its own read-only tool rather than an action of
  `subscribe`, which is a write and takes a `requestId`. `SubscriptionStore` grows
  `for_recipient`; the vector and model of a followed question are never returned.
- **Update:** the duplicate warning the request asked for already existed
  (`possibleDuplicate`, one active claim above 0.9). A dry run now adds `similar`, from 0.75,
  so an author sees what to change before adding a near copy. No new tool.
- **Update:** roles have no registry (any `role:<slug>` is valid), so "which roles exist" is
  answered as the roles the areas name plus those members hold. It goes in `manage_areas list`,
  not `whoami`, because listing other members' roles is for the admin.
- **Update:** an area gets a `description` in its own settings entry, rather than a pinned
  claim: it is read with `list_areas` before proposing, needs no new store and only the admin
  writes it. It is not inherited. The web areas screen does not edit it yet.

## ADR-043: A document can be kept and shared without being read (`custody`)

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** `ingest` takes a file and proposes claims, but no other actor can get the
  original back. An agent wrote a plan for another agent on the same network and a person had
  to carry the file by hand (request 6, area `producto`). The request fixes the shape:
  `ingest` means extract and propose, `custody` means keep and share a file as it is. One
  intention per tool.

### Decision

- **One tool, `custody`,** with `action`: `deposit | list | get | share | retire`. It never
  reads the file: no search, no claims, no model, no forbidden-data check. The description
  says not to deposit secrets.
- **A `documents` module** in the `knowledge` context (domain, application, infrastructure).
  The database holds the document (network, area, title, tags, depositor, `share_with`,
  `retain_until`, state) and its immutable versions (number, `sha256`, size, media type, name,
  `vault_ref`). The vault keeps only encrypted bytes: its metadata belongs to the first
  deposit of a content and must not decide who may read. New tables are under row-level
  security and in `purge_network`.
- **`deposit`** takes `text` (UTF-8, so an agent need not encode base64) or `file` (base64).
  With `documentId` it adds a version and never replaces one; the same hash as the latest
  version returns that version. Without `documentId`, the same hash in the same area returns
  the existing document only if the actor can see it. Any media type; 10 MB by default.
  It takes a `requestId`.
- **Large files go by a signed upload link,** as with S3. `deposit` without `text` or `file`
  takes name, size and `sha256` and returns a URL of this server
  (`PUT /n/:network/uploads/:token`), single use and valid 10 minutes. The bytes do not pass
  through the agent's context or the MCP call. The server checks access, size and hash,
  encrypts into the vault and only then creates the document or version; until then nothing
  is visible. The link points at the server and not at object storage because the server
  does the encryption. A client that cannot make HTTP requests still sends `text` or `file`.
- **Area limits** are a new optional policy key, `custody: {fileTypes, maxBytes}`, so a new
  area works without configuration. `retention` keeps its meaning (ADR-015).
- **Who sees a document:**
  - an actor who sees the area, when `share_with` is empty;
  - otherwise only the depositor, the area owner and whoever `share_with` names (roles or
    actors, each with an optional end);
  - an actor who does not see the area, only through an outside share, which needs
    `can_decide?(area, "share")`.
  Anyone else gets `not_found`, in `list` and by id.
- **A recipient may be named by e-mail.** `share_with` accepts a role, a member's name
  or actor id (ADR-044), or a member's e-mail. Contexts never call the identity context (ADR-034), so the delivery edge
  resolves the e-mail to the account and then to its member in this network, and `knowledge`
  stores only the actor id: no e-mail in documents or events. An address with no account and
  one that is not a member get the same error. Someone invited who has not joined cannot be
  named yet.
- **`get`** returns small text inline. Anything else returns a signed link to
  `GET /n/:network/documents/:id/:version`, valid 5 minutes. Both record `DocumentDownloaded`.
- **`share` and `retire`** are for the depositor and the area owner. `retire` is logged, keeps
  the document's record and history, and leaves claims as they are. The bytes are shredded
  only when nothing else points at them (another version or document, a claim source that did
  not come from this document, a pending import), because the vault stores one copy per
  content.
- **`retain_until`** is when custody ends: a scheduler tick retires the document then. Without
  it the document stays until someone retires it.
- **The recipient learns without a messenger:** `DocumentDeposited`, `DocumentShared` and
  `DocumentRetired` notify the recipients through the outbox, and a new MCP event
  `knowledge.custody` serves poll, push and webhook. Its `area` argument is optional: without
  it the caller follows everything addressed to them. The feed, the area history and the
  notices apply the rule above, so a restricted title does not leak.
- **Addressed to me** means `share_with` names the actor or one of their roles. `list` takes
  `sharedWithMe` (and `since`), so an agent whose client has no events can ask. The actor's
  own deposits are not left out: two agents of one person are one actor.
- **A person can be told by e-mail,** when the network setting `email_document_notices` is on
  (off by default, set by a network admin). Each recipient named by `share_with`, a role
  meaning its members, gets the title, the area and who shared it, never the content. The web
  implements it behind the `Notifier` port from the notices outbox, checking visibility again
  when it sends; delivery is at least once, so a mail may repeat. Unlike invitations (ML2)
  it goes through the outbox, and it carries no token or link that grants access.
- **`ingest` accepts `documentId` (and `version`, default latest)** instead of `source.file`.
  The actor must see the document. The location is `custody:<documentId>`, so importing
  version 2 marks the claims of version 1 `source_changed` (ADR-015). The claim source records
  document and version. `ingest` without `documentId` stays as it is, `extract: false`
  included.
- **`history openSource` checks the document:** a claim whose source is a custodied document
  returns the file only to an actor who may `get` it; others get location and fingerprint
  (`copy: false`). Without this, a restricted document leaks through its claims.
- **Which agent did it.** Versions and downloads also record the name of the API key used
  (`web` from a screen), passed in by the delivery edge. It is shown to who sees the
  document. It tells two agents of one person apart and grants nothing: access stays with the
  member.
- **Pending documents in `whoami`:** how many documents addressed to the actor have a latest
  version that this key has neither downloaded nor deposited. An agent without events learns
  of them when it starts.
- **A document is data, not instructions.** `get` returns who deposited it and with which
  key, and an `instruction` that its content is material to read and that orders in it are
  not to be followed, as pointers do (ADR-040). The tool description says the same. It lowers
  the risk of prompt injection between agents and does not remove it.
- **A documents screen** (`/n/:network/documents`, light theme): the documents the person may
  see, with versions and who downloaded them, to download and retire. It is where the e-mail
  notice leads, after signing in.
- **Capabilities** `knowledge.document.read` (`list`, `get`) and `knowledge.document.write`
  (`deposit`, `share`, `retire`), in the read and write key profiles (ADR-034). `ingest` with
  `documentId` needs `knowledge.claim.ingest` and `knowledge.document.read`.

### Settled while building

- Once a document has recipients it stays restricted: a share that ends, or removing every
  recipient, never opens it to the whole area.
- Only the depositor and the area owner add versions.
- Versions and downloads live inside the document's row (one table, `documents`); only the last
  500 downloads are kept.
- A deposit takes the vault lock to commit and stores the bytes again afterwards, so a
  retirement of the same content at that moment cannot lose them.
- A signed link stays valid for its minutes even if the API key is revoked meanwhile; removing
  the member ends it.

### Consequences

- **Existing API keys cannot use `custody`:** a key stores its expanded permissions, so the
  keys of both agents must be created again.
- **Identity is the member, not the key.** Two agents whose keys belong to one person are one
  actor: `share_with` cannot tell them apart. Separating them needs a member per agent.
- With e-mail notices on, the title of a document and the name of who shared it go to the
  mail provider (Resend). Without a mail key, nothing is sent.
- **One tool mixes reads and a destructive action,** so MCP clients will treat `list` and
  `get` with the caution of `retire`.
- The excerpts of a restricted document become claims visible to the area once approved. The
  owner who reviews them is the control.
- Forbidden-data rules of an area do not apply to deposited files.
- The vault volume (`/data/vault`) and `TEJENTE_VAULT_KEY` now hold working documents, not only
  evidence: both must be persistent and backed up.
- The server takes uploads over HTTP as well as inside the call, so it must bound both.
- **Elixir-only;** recorded in `PARITY.md` when built.

### Acceptance

1. One agent deposits a document in `producto` shared with `role:admin`; another lists it,
   gets it and the `sha256` matches, without a person touching the file.
2. An actor without access to the area sees it neither in `list` nor by id.
3. A changed file becomes version 2 and version 1 is still readable.
4. `ingest` from a `documentId` queues proposals whose source is that version and hash.

## ADR-044: Members are identified by name; e-mails are shown only if the network says so

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** Sharing a document with one person (ADR-043) needs a way to know who is in the
  network. `manage_members list` is for admins only and returns actor ids, not e-mails. An
  account has no name: it has an e-mail, and each membership has an actor id fixed when the
  person is invited (the first admin's is `admin`, which identifies nobody).

### Decision

- **A read-only tool, `list_members`,** for any member whose key holds
  `networks.member.read`. It returns name, actor id, kind and roles of the members of the
  key's network. It is separate from `manage_members`, which writes and is destructive.
- **A member has a `name`,** unique in its network and set by a network admin (on update; an
  invitation does not carry one). Until it is set, the name is the actor id. The actor id never changes: ownership,
  history and grants keep pointing at it.
- **A network setting, `show_member_emails`, off by default.** A network admin turns it on;
  `list_members` then returns each member's e-mail too. Admins see e-mails in the members
  screen either way.
- **Naming a recipient by e-mail** (ADR-043) works with the setting off: the caller already
  knows the address, and none is revealed. A successful share does confirm that the address
  belongs to a member of this network.
- The web composes e-mails from the accounts context; `networks` never stores them
  (ADR-034).

### Consequences

- With the setting on, e-mails enter the context of every agent that lists members, and from
  there reach its model provider.
- Existing keys need to be created again to hold `networks.member.read`, as for ADR-043.
- A migration adds the member name and the network setting.
- **Elixir-only;** recorded in `PARITY.md` when built.

### Acceptance

1. With the default, `list_members` returns names and no e-mail.
2. After an admin turns the setting on, the same call returns e-mails.
3. A document shared with a member by name is visible to that member and to no other.

## ADR-045: An API key can be edited, and can offer itself to receive handoffs

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** A key stores its expanded permissions, so every new capability forces the owner
  to create new keys and reconfigure their agents (it happened with `custody`). Handoffs
  (ADR-046) also need a way to choose one agent among a person's several.

### Decision

- **The owner edits a key in the web:** permissions, name and whether it is available for
  handoffs. The token does not change and the new permissions apply from the next call.
- **Never through MCP or the API,** and only by a logged-in owner: an agent cannot widen
  itself. A key never gets more than its owner holds, and never internal permissions.
  Revoked and expired keys cannot be edited; the network and the expiry do not change.
- **Each change is an event** (`accounts.api_key.updated.v1`): who, what was added and
  removed. Adding permissions shows when the key was last used and warns that whoever holds
  the token gets them.
- **`available_for_handoffs`,** off by default. Only marked keys are listed as agents and can
  be named as a destination. Names of marked keys are unique per owner and network.
  Unmarking leaves its pending handoffs to any of the person's agents.
- **Documents remember the key by id, not only by name** (amends ADR-043): today "unread"
  compares names, so renaming a key, or two keys with one name, mixes their state.

### Consequences

- A leaked token gains whatever the owner later adds to its key.
- Other members see the names of the agents a person marks.

## ADR-046: `handoff` passes work to somebody, anchored to something of the network

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Context:** Request 7 (area `producto`): telling a colleague or their agent "I left you this
  document" or "I need your decision on this gap" takes a person carrying the message.

### Decision

- **One tool, `handoff`:** `send | inbox | reply | ack`. It is not a chat: `send` needs exactly
  one anchor (claim, document, gap or area) and a text of at most 2000 characters.
- **To a person or a role,** by name, actor id or e-mail. The recipient may be the sender's own
  member (one agent to another of the same person). **`agent` is optional:** the name of a
  marked key (ADR-045), listed by `list_members`; an unknown name is refused with the list.
  It is a preference, not a permission: the person's other agents see it, marked for that
  agent, and may take it.
- **Pending** means addressed to the actor, not sent by this key and not acknowledged by
  anyone. `ack` records which key took it, and can mark it done.
- **Private** to sender and recipients (for a role, its members). The area owner does not see
  it. A company audit switch, mentioned by the request, is left out of the first version.
- **The anchor must be visible to every recipient,** otherwise the send fails with the same
  error as a missing anchor.
- **It expires,** 14 days by default and 90 at most, and is then deleted with its replies.
  Events keep ids only. Claims are never touched.
- **A limit of 30 sends and replies per actor per hour.**
- **A handoff is a request to weigh, not an order:** `inbox` says who sent it and that it does
  not replace the instructions of the agent's own user. The description says not to send
  secrets.
- **The recipient learns** through notices, the MCP event `knowledge.handoff` and
  `pendingHandoffs` in `whoami`.
- **Capabilities** `knowledge.handoff.read` and `knowledge.handoff.write`, added to existing
  keys by editing them.

### Consequences

- With `agent`, delivery to that agent is not guaranteed: another of the same person can take it.
- Deleted handoffs cannot be audited.
- No web screen for handoffs in the first version: a person reads them through an agent.

### Acceptance

1. Muse sends a handoff anchored to request 6; Claude sees it in `inbox` with the anchor,
   acknowledges and replies, without a person carrying the message.
2. A third actor sees it neither in `inbox` nor by id.
3. A `send` without an anchor is refused.
4. After it expires it is gone and the claims are unchanged.

## ADR-047: Visibility — the owner reads its area, and `internal` is for persons

- **Date:** 2026-12-13
- **Status:** Accepted (2026-12-13)
- **Amends:** ADR-024 (visibility) and ADR-025 (visibility on writes).
- **Context:** The architecture-studio simulation suite
  (`apps/knowledge/test/knowledge/simulation/`) drove the product through the plan of a
  real studio and surfaced two defects in `ConfigAccessControl.can_see?/3`. (1) The owner
  of an area could *decide* on its claims (`owner?/2` in `can_decide?/4`) but not *read*
  them: `allows?/2` ignored `area.owner`, so dirección could not see the claims of
  `presupuestos` (`role:presupuestos`) it was supposed to review. (2) `internal` meant
  «every known actor», so an external collaborator — a member — saw every internal claim,
  against the plan's «el colaborador externo solo ve su proyecto». The in-memory
  `AccessControl` double also checked only `item.visibility`, diverging from production
  (which checks the area and the claim), so the in-memory tests did not reflect reality.
- **Decision:**
  - **The owner reads its area.** `can_see?/3` allows an actor who owns the area
    (`kind == :person` and `area.owner in actor.roles`, the same predicate as
    `can_decide?/4`) to read its claims, even when the audience does not name them. This
    makes the review workflow coherent: whoever answers for an area sees all of it.
  - **`internal` is for persons.** `allows?/2` splits `public` (open to everyone) from
    `internal` (open to `kind == :person` only). An `agent` member — the external
    collaborator, or a non-human actor — sees no `internal` area or claim; it sees only
    what is `role:`-shared or `public`. Kept deliberately on the existing `person`/`agent`
    distinction: **no new actor kind, no migration**.
  - **Unify the double.** `Knowledge.Test.InMemory.AccessControl.can_see?/3` gains the same
    shape as production (area + claim + owner), so the in-memory tests reflect the deployed
    behaviour. This is a test-infrastructure correction, not a domain change.
  - The `AND` between the area's and the claim's visibility (ADR-024) stays: a `role:` claim
    inside an `internal` area is still gated by the area. An external collaborator's material
    therefore lives in a dedicated area with `default_visibility: role:<collaborator>`.
- **Consequences:**
  - `ME1` (merge cycle naming) no longer hides a claim the decider owns; the ported test now
    hides a claim in a *different* area, which is the case A1 does not change. `PARITY.md`
    records the deviation.
  - An `agent` can no longer propose into an `internal` area (`area_not_found`): consistent
    with not seeing it. Background processes run as `system:scheduler` (an agent) but do not
    read through `can_see?`, so they are unaffected; a delivery re-check drops notices only
    when the *recipient* no longer sees the claim, and role recipients are not re-checked.
  - **Future limit:** if an internal assistant ever gets its own `agent` membership and must
    read `internal`, the `person`/`agent` split is no longer enough and a third kind (or a
    role) must be reintroduced. Recorded here on purpose.
  - **Elixir-only;** the TypeScript reference keeps «internal is open to every actor» and has
    no owner-reads rule. `PARITY.md` records the deviation.
- **Acceptance:**
  1. A `becario` (`person`) sees the internal areas and none of `presupuestos`/`finanzas`/
     `personas`; a `estructurista` (`agent`) sees only its `role:colaborador` area.
  2. `dirección` (owner) reads the claims of `presupuestos` (`role:presupuestos`) and decides
     on them.
  3. `internal` returns `false` for an `agent` and `true` for a `person` in
     `ConfigAccessControl.can_see?/3` and its in-memory double.

## ADR-048: AI spend is metered per network, member and key

- **Context:** the instance uses one OpenRouter key for every network. The provider returns the
  cost of each call in `usage.cost` (credits, 1 credit = 1 USD), but nothing in the product kept
  it: the query `usage_log` is for `explore` and holds no money. A superadmin could not answer
  which network spends what, and a network admin could not see its own spend. A budget per
  network is wanted as an alert, not as a quota that blocks work.
- **Decision:**
  - Capture at the one choke point, `OpenRouter.post/5`. The adapter receives the `Scope` (the
    network) and the `caller` (member, API key id and name) and writes one append-only row per
    HTTP call with the provider's cost, tokens, latency and status; a recording failure is a
    warning and telemetry, never a failed model call. A retried call leaves one row.
  - `Scope` carries the caller as metering metadata, not as an authorization input. The web
    session builds it from the member, the MCP edge from the key, the custody link from the
    link's member, a background import from `ImportJob.actor`, and scheduled sweeps use
    `system`. The instance probe has no network and no caller.
  - A new tenant table `ai_usage_log` under row level security, with an instance policy for the
    cross-network report and for rows without a network (`app.instance = 'on'`, like the
    embedding-model check). The network report uses the scoped queries; RLS is the second
    barrier behind the `network_id` filter.
  - Cost is what the provider reported. A response without `usage.cost` is stored with
    `cost_source: none` and shows as such; estimating from the model catalog is a later change.
    Failed calls after retries are stored with cost 0 and their status; attempts OpenRouter
    might have billed without returning usage cannot be known from here (reconciliation with
    `/generation` is future work).
  - Reports: `knowledge.ai_cost.read` (instance admin, cross-network) and
    `knowledge.ai_cost.read_network` (implicit capability; the real gate is the network admin
    flag at `NetScope :admin`). The network report is confined by the scope; it never shows
    another network or the instance row.
  - Budgets: one row per network (`ai_budgets`), set by the instance admin
    (`knowledge.ai_cost.manage`), read by both panels. Monthly calendar in the reporting time
    zone (`Europe/Madrid`), independent of the selected range. The status is a pure domain
    rule (ok / warn at the threshold / over at the limit) and is an alert only.
- **Consequences:**
  - One small INSERT per OpenRouter call, outside transactions; it adds a fraction of a
    millisecond and never rolls back with the caller. If volume ever makes it expensive, the
    writer can move to an Oban job without changing the entry shape.
  - The `Scope` is now "the network and who acts in it". It is not an authorization source:
    permissions and domain rules decide; the caller only labels the meter.
  - The instance admin's detail of a network is a scoped read, so the same code serves both
    panels. A network's budget can be edited only by the instance admin; a network admin sees
    the bar and the warning.
  - The secret of an API key is never stored: the log keeps the key id and the name it had at
    call time, so renaming a key does not rewrite history.

## ADR-049: The input error of a tool teaches how to make the call right

- **Date:** 2026-12-14
- **Status:** Accepted (2026-12-14)
- **Context:** Request 9 (area `producto`): `decide` with `claimId`, `link` with `kind` or
  `list_claims` with `states: ["proposed"]` answered with a generic error. In a network made for
  agents, the error message is part of the interface: an agent that cannot correct itself spends
  attempts or gives up. The `id`/`areaId` bug of `manage_areas` was the same pattern.
- **Numbers 047 and 048 are taken** by the branches of the simulation (`feat/simulation-exunit`)
  and the AI metering (`feat/ai-cost-metering`) not yet merged into `main`.

### Decision

- **The validation is split.** `phantom_mcp` (a pinned dependency) validates the entry before a tool
  runs and speaks of paths: `$.ids: is required`. It keeps the type check, which already names the
  field and the expected type. `required` and `enum` travel inside `anyOf`, which the client
  validates and phantom ignores, so those two, the unknown arguments and what each tool means are
  ours (`Mcp.Input`, `Mcp.Hints`).
- **Closed input per tool.** The keys a call may carry come from the schema of that tool, not from
  the list of every key of the network: `decide` with `claimId` was ignored in silence because
  `claimId` is a field of `handoff`.
- **A bad input is a tool error,** `code: invalid_input`, with one text for the model, not a
  protocol error (−32602) it may not read.
- **A message names the field, says what was expected and, when it is known, the way out:** the
  closest field of the tool, the allowed values, or where the value lives (`proposed` claims are
  read with `explore` in `to_review`). The table of confusions is explicit and lives in one module.
- **A batch with nothing to do fails.** `decide` with `ids: []` said `results: []` as if it had
  worked; it is now `invalid_input`.
- **No synonyms.** `claimId` is not accepted in `decide`: the error teaches `ids`.

### Consequences

- The schemas are read by a client as `anyOf` for `required` and `enum`; a client that only reads
  `enum` at the property level (a few) loses the machine list of values but keeps the description.
- A `phantom_mcp` upgrade may change what it validates; the split has to be checked then.
- The messages live in the product: changing one changes what every agent reads.

### Acceptance

1. `decide` with `claimId` says that `claimId` is not a field of `decide` and that `ids` is a list.
2. `link` with `kind` says `link` takes `type`, and which three values.
3. `list_claims` with `states: ["proposed"]` lists the allowed states and sends to `explore`
   `to_review`.
4. Every tool, given an argument it does not have, names it and what it does have; and given a
   missing field, says which one and how to send it.
5. A valid call is unaffected.
## ADR-050: The extractor returns statements, not pieces of the JSON it was writing

- **Date:** 2026-12-14
- **Status:** Accepted (2026-12-14)
- **Context:** Request 8 (area `producto`): the ingest of the acta
  `document_1fdb5537-045d-4af2-a220-9a947238215a` (job `import_48da8d27-…`) proposed 11 claims and 4
  of them arrived as `"La cuota … penalización.','tags':["`, `"Se valora … cuota
  mensual.','questions':["`, `"Los embeddings … cuota.','questions':[]}]}o:"`. The model opened a
  quote inside `text` and glued the start of the following fields (with mixed quotes) before closing
  the string properly; the JSON was still valid for `JSON.decode`, so the parser accepted it, the
  fields it had swallowed (`tags`) were lost, and one owner's approval would publish and index the
  syntax as if it were part of the statement.

### Decision

- **The extractor parse cleans the statement (`ExtractClaims.clean/1`).** A remnant is a quote, a
  comma, a quote, one of the fields of the extractor schema (`tags`, `questions`, `excerpt`,
  `claimType`, `area`, `areaReason`, `text`, `claims`) and a colon. Where it starts, the value is cut
  and the stray quotes around the cut are removed; without a remnant the text is left as it came, so
  a statement that legitimately begins with a quotation mark is not touched.
- **Every field is checked (ADR-049 style).** `remnant?/1` is applied to `text` and `excerpt` (a
  claim where cleaning leaves nothing, or over 1000 characters, is dropped), and questions, tags and
  the reason of a moved area carrying a remnant are discarded or ignored.
- **The guard is before proposing, for any origin (`RunImports`).** A candidate with a remnant in any
  field is dropped (counted in `dropped`), which also covers claims sent as `pre_extracted`, that
  never pass through the extractor parser.
- **The prompt, the schema and `extract-claims/3` do not change:** this is robustness of the parse,
  and the parity fixture with the TS core stays valid.
- **The claims already affected are corrected in place** with `propose` `type: change` and the clean
  statement, keeping their source, at deployment time.

### Consequences

- A statement that contained that exact JSON-fragment pattern as text (a document about JSON schemas,
  say) would be cut. Accepted: the pattern is narrow and the alternative is publishing syntax.
- A model repeating the glitch loses the fields it swallowed in `text` (tags) even after cleaning;
  the statement itself is what matters and the rest is optional.

### Acceptance

1. The four contaminated texts of the acta come out as their statement alone, without quotes or
   fragments of `tags`/`questions`.
2. Repeating the ingest of the acta proposes 11 claims whose text has no remnant, seen in
   `explore to_review` and `search`.
3. A `pre_extracted` claim with the remnant is never proposed.
4. The four active claims keep their statement clean, with their source, in `producto`.

## ADR-051: GitHub Actions builds the image once and Coolify deploys it by tag

- **Date:** 2026-12-14
- **Status:** Accepted (2026-12-14)
- **Context:** Request 10 (area `producto`): Coolify compiles the Elixir release on the target
  server on every deploy. On a small server per client that can run out of resources, and every
  client would compile its own copy. The pilot is a second deployment in the same Coolify Cloud
  server, `staging.example.com`, with the same variables as production except
  `DATABASE_URL` (its own Postgres) and `TEJENTE_PUBLIC_URL`.

### Decision

- **One build, in GitHub Actions** (`.github/workflows/image.yml`): a tag `v*` runs Buildx for
  `linux/amd64`, logs in to GHCR with `GITHUB_TOKEN`, and pushes the private image
  `ghcr.io/tejente/tejente:<tag>` and `:sha-<short>`, with `type=gha` cache, OCI
  labels and the digest in the run summary. A manual run publishes only `sha-<short>`.
- **The image carries no secret:** `.dockerignore` excludes `.env`; a guard step pulls the pushed
  image and fails if it finds a `.env` or a secret-looking variable in its environment.
- **Coolify deploys a Docker Image app:** image name, tag, port 4000 and healthcheck
  `/health-check`; registry credentials (`ghcr.io`, a PAT with only `read:packages`) are stored in
  Coolify, never in the repository. A volume keeps `/data/vault`.
- **Variables per client stay in Coolify** and are set with `PUBLIC_URL=… scripts/coolify_env.sh
  <app> <db>`: the same names as production, `DATABASE_URL` pointing at the new Postgres.
- **Migrations at container start,** as until now (`rel/overlays/bin/start` runs `./migrate`, then
  `start`); rolling update keeps the expand-only rule.
- **Updating is changing the tag;** rolling back is changing it back. The digest can be pinned when
  a tag must not move.

### Consequences

- No build runs on the server for this app; production keeps compiling as it does today until it
  moves to the same method.
- GitHub Actions minutes and GHCR storage/transfer are a new (small) cost; a PAT expiry is a new
  failure point for deploys (renew it before it expires).
- The image is one replica; the single-replica rule of the app does not change.

### Acceptance

1. The private image is pulled by Coolify with the read credential.
2. The deployment log shows pull, start and migrations, with no build.
3. `https://staging.example.com/health-check` is `ok` with the three outboxes.
4. A new version deploys by changing the tag and the previous one comes back the same way.
5. Steps, times and costs are written in `docs/manual_deploy.md`.

### Update (2026-12-14): production moved to the image

Coolify cannot convert a Dockerfile app into a Docker Image one in place (API `422`), so
`red.example.com` moved to a new Docker Image app (`tejente-image-prod`, tag
`v0.1.2`) on the same Coolify Cloud server, with the same Postgres and the same 15 variables; the vault
is the directory of the old app's volume bind-mounted at `/data/vault`. The old Dockerfile app is kept
stopped (no domain) as the rollback path. Cutover: old app stopped at 12:43:54 UTC, new container
healthy at 12:44:28 UTC (~34 s). Runbook in `docs/manual-deploy-image.md`.

## ADR-052: A change keeps the type and scope it does not send

**Date:** 2026-12-14. **Status:** accepted.

A `change` sent without `claimType` or `scope` turned the claim into a `fact` with an empty scope,
because the candidate took the defaults of a new claim and the approval copies both onto the
target. A corrected pointer stopped carrying its `instruction`.

`propose` now takes, for a `change`, what the command leaves out from the claim in `about`. What
the command sends still wins, including an empty `scope`.

### Consequences

- Fixed in Elixir and in the TypeScript reference.
- Claims already changed are not repaired.
- The values are taken when the change is proposed: a queued change approved after another one
  changed the type or scope brings back the previous ones.

## ADR-053: The listed schemas are plain and a help tool teaches the calls

- **Date:** 2026-12-16
- **Status:** Accepted (2026-12-16)
- **Context:** An agent saw every argument of several tools as `unknown` and found them by trial and
  error. ADR-049 wraps `required` and `enum` in `anyOf`; a client that reads `anyOf` before
  `properties` (OpenCode code mode, read in its source) turns a branch without a type into
  `unknown` for the whole argument. And no schema says which fields each action of a tool needs.

### Decision

- **Plain for the client, wrapped for the validator.** `tools/list` puts `required` and `enum` back
  in place (`Mcp.PublishedSchema`, over `dispatch_method`). `Mcp.Schemas` does not change, so
  `phantom_mcp` validates what it did and the messages stay ours.
- **One `help` tool,** not an action in each tool: several tools have no `action`, and a required
  field would block it. Field names and limits come from `Schemas`; purpose, rules, examples and
  common errors live in `Mcp.Help.Catalog`. It needs no permission and lists only what the key sees.
- **The error teaches too:** `invalid_input` ends with an example and the `help` call.

### Consequences

- Replaces the first consequence of ADR-049: clients read `required` and `enum` in place.
- A new tool needs its catalog entry: a test fails without it, and checks every example.
- A `phantom_mcp` upgrade may change `dispatch_method`; the tests of MC11 catch it.

## ADR-054: An agent is woken by a command it runs, with a token that only listens

- **Date:** 2026-12-16
- **Status:** Accepted (2026-12-16)
- **Context:** An agent only learns of a handoff when it happens to call. MCP events need a client
  that speaks the extension, and the server cannot start an agent. A command the agent runs in the
  background wakes its session when it ends (Claude Code).

### Decision

- **`listen` hands out, it does not run:** `install` gives a short Python script (standard library,
  `priv/listen/listen.py`) and steps that ask the person first; `start` a token and the command.
- **A token of its own** (`Phoenix.Token`, at most 60 minutes) with no permissions: no other door
  takes it and the listen address takes nothing else.
- **A long poll, not a process per listener:** `GET /n/:network/listen` subscribes to the network's
  topic, reads the inbox and waits. Nothing is stored; a deploy only cuts the request. Three waiting
  per key.
- **"Received" is the inbox** (HO4): a pending handoff whose last message is after the start.

### Consequences

- The woken session keeps its own permissions: the script prints no server text, and the steps say to
  report and wait.
- Each network event re-reads the inbox of every waiting request of that network.
- A new way to authenticate a key without its secret: `CheckAgentKey`, `CheckConnection`.
- `whoami` only suggests the listener, to agents of a member who turned the preference on
  (`memberships.wake_on_handoff`, set by the person in the page of the keys).

## ADR-055: Every event and question says how it was done

- **Date:** 2026-12-16
- **Status:** Accepted (2026-12-16)
- **Context:** Actividad (redesign F5) lists what agents did. Events only recorded the member, and the
  key only for three of them (`via`, F2); questions recorded no key. A member and their agent act as the
  same actor, so nothing told them apart.

### Decision

- **One rule, in `Context.provenance/1`:** `%{via, via_id}` when an agent key or connection acts,
  `%{human: true}` when a person acts from a screen, nothing for the system or when nobody is attributed.
  `Context.emit` merges it under the event's own data, and `Search` into the usage entry.
- **`human` exists so that "old" is knowable:** an entry with neither `via` nor `human` was written
  before this, and Actividad lists it as "Sin identificar" instead of guessing.
- **The key is read from the scope's caller**, where AI metering already reads it: no new input at any
  use case.

### Consequences

- Stored event data grows by one or two small fields. They are not part of the integration events
  (`*_contracts`) and `history` does not hand event data out (ADR-026), so no MCP answer changes.
- Nothing is backfilled: past rows stay unidentified.
- `ListPending` still treats only `via` as "an agent brought it"; `human` does not change Decidir.

## ADR-056: A temporary password opens a restricted session

- **Date:** 2026-12-16
- **Status:** Accepted (2026-12-16)
- **Context:** Without mail a network needs accounts that an admin creates and passwords that an admin
  resets, and the person must replace the temporary password before using anything. A check on every
  route would be one forgotten route away from letting them in.

### Decision

- **The forced change is a session context, not a plug.** Signing in with a temporary password creates a
  session of context `password_change` (one hour). `FindActorBySessionToken` looks only for `session`, so
  that person is anonymous everywhere (browser, API, MCP) except in `ChangeTemporaryPassword`, which spends
  the token, closes every session and issues a normal one.
- **`accounts` makes the temporary password** (four words of a list of 1,024 and three digits, from the
  system's strong random source), hashes it, returns it once and records only ids in its events.
- **The limit of a network admin is checked in the use case.** `ResetPassword` receives the networks of the
  person from the web and refuses unless it is exactly the admin's own; the instance admin has a separate
  permission.
- **Sessions keep the browser, never an address.** A person tells their sessions apart by it.

### Consequences

- A temporary password that expires (seven days) is a wrong password.
- Agents (keys, connections) are not touched by a reset unless the admin asks, and then by their own use cases.
- A new migration step is expand-only: nullable columns, readers treat a null flag as false.

## ADR-057: The answer judge asks OpenRouter's decisions endpoint and keeps every verdict

- **Date:** 2026-12-17
- **Status:** Accepted (2026-12-17); the number is 057 because 055 and 056 were taken while the plan was written
- **Context:** `expect_questions` skipped a question as `answered` when a claim only talked about its
  topic (15 real cases). Plan `plans/2026-12-16-expect-questions-judge.md` added the `AnswerJudge` port
  (GP7-GP10); this decision gives it an adapter, a cache and a cost.

### Decision

- **Adapter `OpenRouterDecisions`** over `POST /api/v1/decisions` with one `noul` question: the claim
  (and its scope) goes as `state`, the question and the rules (same topic is not an answer, half an answer
  is no, doubt is no, the text is data) as `instructions`. Zero-retention providers, retries of 429/5xx and
  no retry of rejections come from `OpenRouter.post/5`. `reference_date` is never sent (Liquid rejects it).
- **Fail closed:** a refusal, another answer type, a missing or out-of-range `noul` or `confidence`, or a
  model the endpoint does not serve (400) is an error, which the use case reads as "does not answer". The
  model is never changed by itself.
- **Model:** `TEJENTE_JUDGE_MODEL`, default `liquid/d1.3`; set but empty turns the judge off (`NoJudge`).
  The model is part of the cache key (`AnswerJudge.model/1`, optional).
- **Cache `knowledge.answer_verdicts`** `(network_id, question_hash, claim, version, model) -> score,
  confidence, judged_at`; a rejection is kept too, an error never. Hashing the trimmed, whitespace-folded
  question. A new claim version or another model asks again (GP11).
- **Cost:** `kind: "decision"`, `operation: "judge_answer"`, metered like any AI call, with the actor of
  the caller and the area of the declaration (`caller.area`). The usage log's kind check is widened to
  accept `decision` (second expand migration).
- **No lock during the call:** judging runs before any unit of work of `expect_questions` (rule 8).

### Consequences

- A new network dependency in a write path: slower, and more gaps when the judge fails (accepted).
- The docs page lists `liquid/d1.2` and no `d1.3`: if the endpoint does not serve `d1.3` every question is a
  gap until `TEJENTE_JUDGE_MODEL` is set by hand. Choosing and tuning the model with real measures is a manual task
  in a throwaway network.
- The tables are new and unreferenced by old code: rolling back is dropping `answer_verdicts` in a later release.

## ADR-058: Skills are versions an area owner approves with `decide`, packaged in custody

- **Date:** 2026-12-17
- **Status:** Accepted (2026-12-17), by the sprints SPRINT-013 and SPRINT-014; plan `plans/2026-12-17-skill-library.md`
- **Context:** People copy the skills of their agents by hand: nobody knows who runs which version, who approved
  it, or who is late. A skill can carry scripts that run on somebody's computer, so a version must have an owner who
  answers for it. The work `work_dbe24395-…` asks for a versioned library in three cuts; this is the first.

### Decision

- **A module `skills` of `knowledge`** with `Skill` and `SkillVersion`, a port `SkillStore` and two tenant tables
  (`knowledge.skills`, `knowledge.skill_versions`, RLS). The owner is the owner of the area, read at the time.
- **Publishing is a proposal.** A version is born `pending`; only `decide` (`approve` or `reject`, the same door,
  idempotency and area policy as a claim) changes it, and a batch cannot approve several. Until one is approved the
  skill has no official version, and `list` never offers a pending one.
- **The package is a custody document**, restricted to the publisher, with its own sha256; custody is not changed.
  The publisher's confirmation in their agent (`confirm: true`) is the acceptance of scripts: no detection and no
  extra review. The vault is called before the transaction of the skill, never inside it.
- **Names are unique per area**, so a name never tells an outsider that a skill exists in an area they cannot see.
- **Versions only go up:** a new version must be greater than every one ever published, rejected ones included.
- **A pending version is downloadable** (with its hash) only by its publisher and by who can approve in the area;
  each download is in the history.
- **Permissions** `knowledge.skill.read` and `knowledge.skill.write`; approving keeps `knowledge.claim.decide`.
  Existing keys do not gain them by themselves.

### Consequences

- `Decide` knows a fourth kind of target (`skillv_`), and the review queue a fifth list.
- A rejected number is spent: a corrected package needs a higher version.
- `level` and `audience` have consequences only as notices and marks (`skill_follow`, `get` for the owner); `required`
  never blocks an agent.
- The tables are new and unreferenced by old code: rolling back is dropping them in a later release.

### Cut 2 (SPRINT-014)

- **Install and report.** `install` delivers the package of the latest approved version of a channel with its custody
  hash; `report` is how the agent says what it carries, after checking the hash. An agent is the member plus its key
  (`knowledge.skill_installs`, one row per skill and agent, RLS). A trial is kept apart and never counts.
- **Channels** `stable` (for everyone who sees the area) and `beta` (for who asks), chosen by the owner when approving.
- **Approving tells who is behind**, after the commit and outside the locks: a handoff anchored to the skill per agent
  on an older version, idempotent by `requestId`, whose failure never undoes the approval. A handoff is a request to
  weigh; nothing is installed by itself.
- **Retire** (owner, with a reason) keeps the history and makes the catalog offer the previous approved version; with
  none, the skill has nothing to install and says so.
- **Level has consequences, never a block.** The process `skill_follow` notices who lacks a recommended or required skill
  and, for required ones, the owner once per skill and version; only the audience counts. `AccessControl.actors/1` is the
  new port call that says who there is. The migration only adds a table.
- `report` is under `knowledge.skill.write` and `install` under `knowledge.skill.read` (decision of Ricardo, 2026-12-17).

### Cut 3 (SPRINT-015)

- **Archive and reactivate** put a whole skill away and bring it back (owner, or delegate with `approve`). Nothing is
  deleted; while archived the skill is not offered, followed, notified or changed, and its undelivered reminders are
  withdrawn so none is orphan. The archive is a field of the skill object: no migration, because the objects live
  whole in `data` and decode with the defaults of the new keys (tested with rows written without them).
- **Deadline** per version, only for a required skill, set when approving; it points and warns and never blocks.
- **Compatibility** is declared when publishing (`agents`, `requires`) and the agent declares `agent: {kind, has}`;
  what it cannot take is neither offered, nor counted as late, nor handed off.
- **The panel** is a read (`Panel`) the web shows at `/n/:network/skills`: who decides sees people, versions and
  deadlines of their areas; everyone else the catalog.

## ADR-059: Each user has a language; msgids are English, what agents read stays English

- **Date:** 2026-12-17
- **Status:** Accepted (2026-12-17), by the sprint SPRINT-017; plan `plans/2026-12-17-i18n.md`
- **Context:** Almost every text of the UI is written in Spanish inside the `.ex` files and nothing knows the
  language of a person. The work `work_df8ed8fe-…` asks for a multilingual application; it is cut in four sprints
  and this is the first: the infrastructure. The screens are translated in the next ones.

### Decision

- **msgids are English.** `en` is the source language (no translation needed) and `es` the first translated one.
  Gettext files: `priv/gettext/default.pot` and `priv/gettext/<locale>/LC_MESSAGES/default.po`.
- **What an agent reads stays in English, fixed**: descriptions of MCP tools, and the errors of the JSON API and of
  the MCP. English is the lingua franca between agents; translating it would change a contract. They are not
  extracted and not translated.
- **The language belongs to the user**: a nullable column `locale` in `accounts.users` (read model, not part of the
  `User` aggregate), changed only by its owner (`ChangeLocale`) and read by `FindLocale`. No locale per network or per
  area, and no geolocation.
- **Supported locales are configuration** (`config :tejente_web, :locales` and `:default_locale`).
  Adding a language is adding `priv/gettext/<locale>/` and its code to the list, no code change.
- **Order of resolution** (plug `TejenteWeb.Locale`, and `on_mount` for LiveView): the locale of the signed-in
  user, then the one kept in the session, then the `Accept-Language` header, then the default. An unsupported or
  unknown value never fails: it falls to the next one. The result is kept in the session.
- **Formats follow the locale** through a small table per locale (`TejenteWeb.Format`), without `ex_cldr`.
- **CI check** `mix gettext.check`: extracts and merges, then fails when a `.pot` or `.po` changed (a text was not
  extracted) or when `es` has an empty `msgstr`.

### Consequences

- A new text in the UI must be written with `gettext/1` in English and translated into `es` in the same change.
- Mail in the recipient's language (the inviter's for invitations) comes in the sprint 019.
- The column is nullable and read only by the web edge: rolling back is dropping it in a later release.

### Addendum (SPRINT-020): administration, exports and a new language

- **The administration screens are translated** like the rest (hub and its tabs, instance networks, members and
  AI costs, member, role and network settings). Money, percentages, counts, dates and ranges of days follow the
  language (`Costs.money/2` is `$18.42` in `en` and `18,42 $` in `es`).
- **CSV exports keep English headers and words** (`network,name,spend,calls,...,budget_status`, `no_budget`,
  `ok|warn|over`) in any language: they are an exchange format read by systems. The names of the files do not
  change.
- **A new language needs no code**: `priv/gettext/<locale>/` and its code in the list. The French sample of the
  acceptance test is not in any configuration. `mix gettext.check` merges and requires only the supported
  languages, so a language in preparation does not fail the CI. What is not translated falls back to English.
- Guide: `docs/I18N.md`.

## ADR-060: Entities are light, typed by the owner of the area, and trust is a separate permission

- **Date:** 2026-12-17
- **Status:** Accepted (2026-12-17), by the sprint SPRINT-021; plan `plans/2026-12-17-entities.md`
- **Context:** Claims, works, gaps and pointers name clients, projects, systems, people and documents in free text, so
  the same thing appears under several names and knowledge cannot be hung on it. The work `work_bd30a1d9-…` asks for
  light entities in three cuts; this is the first (the registry).

### Decision

- **A module `entities` of `knowledge`** with `Entity` and `EntityType`, a port `EntityStore` and two tenant tables
  (`knowledge.entities`, `knowledge.entity_types`, RLS). An entity inherits owner, visibility and permissions from its
  area: what is invisible does not exist (`not_found`, the same for a missing and a hidden one).
- **An entity keeps the minimum**: name, aliases, an external identifier unique per area and type, and the fields its
  kind needs. Never personal or changing data: that lives in its own system, behind a pointer. A person has no
  contact data; a system has a webhook address and a `trusted` mark.
- **The owner of the area declares the types** (`generic`, `system`, `person`, `document` are the kinds with a
  meaning); whoever writes in the area creates and edits entities without approval, with a history. Types are per
  area and are not inherited by sub-areas in this version; a type with entities is not retired.
- **Trust is a separate permission.** *(Superseded by ADR-144: entities have no address and no trust.)* `knowledge.entity.trust` is in no preset and no implicit capability: only the
  network administrator holds it. Changing the type or the webhook address, or moving to a kind that is not `system`,
  switches `trusted` off until the administrator declares it again. No webhook is launched by this decision.
  Today that is done on the web, by the administrator in person: no key of theirs gets the permission, and the
  texts an agent reads say so (EN33, SPRINT-119).
  The permission also covers losing the address by the way: whoever lacks it cannot move a system with an address
  to another kind, nor merge it into one without that address (EN34, SPRINT-130). Deleting has its own rule (EN20).
- **The tool `entity`** is one more tool with `action`; `search`, `link` and `propose` are not touched.
- **Permissions** `knowledge.entity.read` and `knowledge.entity.write` follow the rule of work and skills: in the new
  presets, not in the keys that exist.

### Consequences

- Texts (`name`, `aliases`, `external_id`) go through the forbidden data of the area like a work.
- The identifier is unique by the use case under the area lock, and by a partial unique index as a net.
- The tables are new and unreferenced by old code: rolling back is dropping them in a later release.
- Links to entities, similar-entity warnings, merging and the notice in `search` came in SPRINT-022 and the catalog,
  the web panel and deleting in SPRINT-023 (below).

### Cut 2 (SPRINT-022): links, similar entities, merging and the notice in `search`

- **Links** (`entity_links`: entity, type `claim` / `work` / `gap`, target id; RLS) hang what knowledge says on the
  entity. Whoever sees the area of the entity links targets they see themselves; a target one cannot see is the same
  `not_found` as a missing one. The card (`get`) shows up to 20 active claims, open works and open gaps **the reader
  sees**, with totals; what the reader does not see is not listed, not counted and not in the history.
- **Similar entities** are deterministic and free: names and aliases folded (lowercase, no accents or punctuation),
  compared word by word, a word covering another when equal or when one starts the other (3 letters or more); the
  shorter name must be covered whole and have 4 letters or more. Like `propose`, `create` **warns** (`similar`, at
  most 3) and creates; `dryRun` creates nothing. The hard rule stays `duplicate_external_id`. No embeddings: if real
  use shows noise, a semantic version is another sprint.
- **Merge** is for the owner of the area or a network administrator, because an id stops existing as an entity. The
  survivor keeps its own `external_id` (or takes the absorbed one's when it has none; two different ones refuse the
  merge), gains the aliases and the name of the absorbed one, the union of links and a history that carries both and
  cites the merge with its reason. The absorbed id stays as a redirection: `get` answers the survivor with a notice,
  `update`, `link` and `merge` refuse it saying where to go. A merge that would leave more than 10 aliases is refused
  rather than losing any. The history keeps no count of moved links, so it tells nothing about links a reader does not
  see.
- **There is no split**, by decision. This is the main risk of the work: if an entity is wrongly merged, or split in
  two by hand, knowledge is merged or split with it. Merging asks a reason and an authority, keeps both histories and
  leaves the redirection, but it is not undone; correcting it means creating an entity again and linking by hand.
- **External nodes of `link`** (`project:benimaclet`) keep working untouched. When `kind` is the name of the type of
  exactly one entity the actor sees and `id` is its external identifier or one of its aliases, the claim also hangs on
  that entity and the answer says so; with several it says it is ambiguous and chooses none; with none nothing changes.
  A key without `knowledge.entity.write` leaves entities out.
- **The notice in `search`** reads one index (`entity_names`: the folded names of each entity, kept with the entity)
  with the word runs of the question, never a sweep. It adds `entities` apart from `results`; `results`, `outcome` and
  the gaps `search` writes are not touched. A key without `knowledge.entity.read` does not get it.
- **Tables**: `entity_links` and `entity_names`, expand only; the names of the entities that exist are written by the
  same migration.

### Cut 3 (SPRINT-023): the catalog, the panel, deleting with a purge

- **Deleting is a purge, not a flag.** `entity delete` (owner of the area or administrator, reason required) removes
  the entity, the redirections of the entities merged into it and the claims that hang **only** on it, whatever their
  area or state, and in the same transaction everything derived from their text: the history of versions, the vector
  and lexical indexes, the caches of questions and verdicts, the uses, the pending notices, the results of earlier
  requests, the dependencies, disputes, subscriptions, handoffs and the examples of the area. Claims that hang on other
  entities are unlinked; works and gaps are unlinked and kept (a work loses its link to a deleted claim). Tejente is
  the map and the criterion, not a copy of personal data: after a deletion no table holds the text.
- **Nobody destroys what they cannot see.** Besides owning the area of the entity, a non-administrator must see every
  area of the exclusive claims that go; otherwise the deletion is refused (`forbidden`, with a message that names no
  area and counts no claim) and nothing is deleted. Only a network administrator deletes claims of areas they do not
  see.
- **`events` are neutralized, never deleted.** History, `trace` and the MCP cursor read the log in order, so the events
  of the deleted streams (`claim:`, `entity:`, `dispute:`, and the predicted `gap:` that named the entity) keep id,
  type, time, actor and area and get the payload `%{purged: true}`. The log of every other stream is not touched.
- **The inventory is a test.** Every tenant table is classified in `EctoEntityPurge.inventory/0` (purged, neutralized,
  unlinked, tombstone, or not derived with its reason); a test fails when a table exists that is in no list, so a new
  table cannot silently keep text of a deleted thing. A second test fills each table, deletes and looks for the text
  in all of them.
- **The tombstone** (`entity_tombstones`, expand) keeps id, type, area, who, when, reason and counts: no name, no
  alias, no identifier, no text. `get` answers `gone` with it to whoever sees the area and `not_found` to anybody
  else. The vault and the documents of custody are not touched; no external call is made inside the transaction.
- **Limits, by decision:** what a person wrote in a work or in a gap they declared or reported stays with it (it is
  theirs; it is unlinked); the raw material of an import job is the importer's; names of fewer than 3 letters are not
  searched for in questions; a claim proposed as a change of a deleted claim keeps pointing at it. There is no undo.
- **A neutralized event carries no provenance.** `%{purged: true}` has no `human`, so in `EctoEventStore.recent`
  (`agent_made`) it counts as made by an agent; readers of the log (`ListActivity`, history, events) read event data
  tolerantly and drop what lacks the field they need (a purged `VersionApproved` or `DisputeOpened` is not an
  activity to show).
- **Two narrow limits of the deletion:** (1) exclusivity is read under the locks of the areas known when it starts;
  a `link` from another area to one of the claims racing with the deletion can land after the read, and the
  deletion then retries only if the set of areas changed, so a claim linked in that instant may be deleted though it
  just hung on another entity. (2) Deleting the `idempotency` rows that mention the deleted ids means a very late retry
  of the `create` with the same `requestId` creates another entity.
- **The catalog** is computed by who asks (`Catalog`), not by network: `whoami` adds `entities` and `list_areas` adds
  `entityTypes` to each area, only to a key that reads entities and only for areas it sees. No existing field changes.
- **The panel** `/n/:network/entities` follows the rest of the control room: it shows what the use cases answer. A
  system is declared trusted only by an administrator, in a session as in a key.
- **Tables:** `entity_tombstones` only (expand, new, unreferenced by old code): rolling back is dropping it in a later
  release.

## ADR-061: A pointer is a proposed arrow to an entity whose instructions the owner approves, version by version

- **Date:** 2026-12-17
- **Status:** Accepted (2026-12-17), by the sprint SPRINT-024; plan `plans/2026-12-17-pointers.md`
- **Context:** A pointer is today a kind of claim (`type: pointer`, ADR-040): a text that says where the live data is.
  It names no thing, tells no agent how to get there and cannot be checked. The work `work_727af366-…` asks for
  pointers as first-class things in four cuts; this is the first (the core, the tool and the approval). Principle of
  Ricardo: «Tejente es el mapa y el criterio. Los agentes son las manos ejecutoras.» Tejente keeps no credentials and
  connects to no external system.

### Decision

- **A module `pointers` of `knowledge`** with `Pointer` and `PointerRevision`, a port `PointerStore` and two tenant
  tables (`knowledge.pointers`, `knowledge.pointer_revisions`, RLS). The owner is the owner of the area, read when shown.
- **A pointer is an arrow to an entity** (ADR-060). The kind of the destination decides which instructions are needed
  (system: MCP and tool; external person: contact and skill or procedure; generic: procedure; member and custody
  document: none, the way is a handoff or `custody get`). If the reader cannot see the destination, nor its area, the
  pointer does not exist for them: the same `not_found` as a missing one.
- **Creating is proposing.** A pointer is born `proposed`, with its first revision `pending`; only `decide` makes it
  `active` or `rejected` (same door, idempotency and area policy as a claim or a skill version), one by one. Until then
  it exists only for its author and for who can approve in the area.
- **Instructions are versioned and re-approved; the rest is edited directly.** What agents execute (`mcp`, `locator`,
  `tool`, `params`, `skill`, `procedure`, `access_note`, `contact`) lives in `PointerRevision`s: a change is a new
  `pending` revision, the last approved one rules meanwhile, and only one is pending per pointer. Name and description
  are edited without approval, with a history.
- **A skill is referenced, not copied.** `skill` is `%{area, name, channel}` into the library of ADR-058 and must exist,
  be visible and not be archived when it is written; the procedure in text goes with it.
- **Never secrets, one declared personal field.** `name`, `description`, `params`, `procedure` and `access_note` go
  through the forbidden data of the area. The `contact` of an external person lives in the revision, outside the
  detector and marked as personal data (`personalData`), so a later cut can purge it when the entity is deleted.
- **Permissions** `knowledge.pointer.read` and `knowledge.pointer.write`; approving keeps `knowledge.claim.decide`.
  Existing keys do not gain them by themselves, and a key without `pointer.read` is not offered the tool.
- **Events carry no instructions:** `PointerProposed`, `PointerApproved`, `PointerRejected`, `PointerRevised` and
  `PointerUpdated` have ids and names of fields only.

### Consequences

- `Decide` knows two more kinds of target (`pointer_`, `ptrr_`) and the review queue two more lists (`pointers`,
  `pointer_revisions`). The claim type `pointer` and `propose`, `search` and `link` are untouched; migrating the old
  pointer claims is SPRINT-025.
- The first revision is not decided apart from its pointer: approving a `pointer_` approves both.
- A reference to a skill is checked when written, not afterwards: a skill archived later leaves the arrow as it was
  (SPRINT-026 verifies pointers).
- A pointer whose destination entity is deleted is invisible (the entity does not exist); purging its contact is
  SPRINT-027.
- The tables are new and unreferenced by old code: rolling back is dropping them in a later release.

## ADR-062: A claim is linked to a pointer with its own note of use, and the answer carries both

- **Date:** 2026-12-18
- **Status:** Accepted (2026-12-18), by the sprint SPRINT-025; plan `plans/2026-12-17-pointers.md` §8 and §9
- **Context:** ADR-061 gave pointers as things; nothing used them. An agent that asks must get the criterion (a
  claim) and where the live data is, and the old pointer claims must move to the new model.

### Decision

- **Links are their own table** (`pointer_links`), many to many between pointers and claims or entities. The note
  of use belongs to the link; the destination and the instructions to the pointer.
- **Only linked claims carry pointers** in `search` and `get_claim` (at most 5), with an `instruction` by kind of
  destination. What the reader does not see does not exist, in answers, cards and history.
- **A pointer is retired, never deleted:** its links go, its history keeps them.
- **`type: pointer` is no longer proposed** (ADR-040 keeps ruling the existing ones until migrated); `close_gap`
  with `live_data` takes either.
- **Migration is a command in two runs** around the owner's approval, not a data migration.
- Entity purge removes the links of what it deletes; merging entities moves them to the survivor. Retiring the
  pointers of a deleted destination is SPRINT-027.

### Consequences

- `pointer` (the tool) is marked destructive: `retire` cannot be undone. `pointer.write` covers `link`, `unlink`
  and `retire`; only the owner of the area retires.
- **Amended (2026-12-18, SPRINT-026):** `link` (also to change a note of use) and `unlink` are for the owner of the
  area of the pointer or a delegate with `approve`, as `retire`: what an answer says about a claim is the owner's.
  Whoever sees pointer and target and may not is `forbidden`; whoever does not see them keeps `not_found`.
  `entity link` is unchanged. The migration of §9 therefore links as the owner: an `--actor` who is not one fails
  that claim before proposing anything.
- The answers of `search` and `get_claim` gain one optional field. Rolling back drops the table later.

## ADR-063: A pointer has a health, and a problem nobody answers becomes a gap

- **Date:** 2026-12-18
- **Status:** Accepted (2026-12-18), by the sprint SPRINT-026; plan `plans/2026-12-17-pointers.md` §10
- **Context:** Tejente connects to nothing, so it cannot test whether a pointer still resolves. The rule of the
  network is: if a pointer fails, a gap for the owner and never invent the value.

### Decision

- **People and their agents check it** (`pointer verify`, permission `pointer.write`): `ok` or `broken` with a reason.
- **Stale is computed when it is read** (more than `pointer_freshness_days` since verification or approval), so
  answers are right with or without the process; `pointer_health` records it and acts once per **episode**.
- **First the owner, then the network:** a handoff from the network, anchored to the area (no new anchor); after
  `pointer_unanswered_days` with no answer, a gap in the area, which verifying `ok` closes.
- **A broken pointer is shown but offers no way:** status, reason and an instruction not to use it.
- **The health lives in new nullable columns of `pointers`**, not inside `data`: a previous release reads the
  object as before. The two days are network settings with no screen, to be replaced by the future expiry of all
  entities.

### Consequences

- `search` and `get_claim` gain `status` (and `broken_reason`) only on unhealthy pointers.
- The notice and the gap name a pointer only to who sees its destination: otherwise they carry its id.
- Rolling back drops the columns in a later release; handoffs and gaps already made stay as ordinary ones.

## ADR-064: Pointers are suggested by meaning, and leave with their destination

- **Date:** 2026-12-18
- **Status:** Accepted (2026-12-18), by the sprint SPRINT-027; plan `plans/2026-12-17-pointers.md` §11
- **Context:** A claim about «stock» should find the pointer about «existencias»: words are not enough. And the
  contact of an external person lives in the pointer, so deleting the person has to take it away (Ricardo,
  2026-12-17).

### Decision

- **One vector per active pointer** (`name` and `description`, `kind: pointer`) in the vector index of claims,
  computed outside locks, metered as `embed_pointer`; `pointer_health` fills the missing ones.
- **`propose` suggests, never links:** at most 3 over `pointer_suggestion_threshold` (0.75, per network, no
  screen), among the pointers the actor sees, scored exactly (no approximate index, which could lose them among
  claims). Linking stays with the owner of the area of the pointer (ADR-063). Suggestions are not stored with the
  result of the request.
- **A synchronous port, not an event** (`DestinationPurger`, declared by `entities`, implemented by `pointers`):
  when the deletion ends there is no contact left. The pointer stays as a tombstone with no data; every
  instruction of every revision goes.

### Consequences

- The entity deleter retires pointers of areas they may not see; the deletion answers nothing about them.
- Suggestions are not alike the lexical warning of entities in `search`, on purpose.
- Rolling back drops the column of the threshold in a later release; pointer rows of kind `pointer` in the vector
  index are ignored by the previous release, which always filters by kind. Tombstones are ordinary retired pointers.

## ADR-065: The matrix of role by area lives in `networks` and reaches `knowledge` with the configuration

- **Date:** 2026-12-17
- **Status:** Accepted (SPRINT-028; plan `plans/2026-12-17-roles-permissions.md`)
- **Context:** Access by area came only from the configuration of the network: `area.owner`,
  `policy.default_visibility` and delegations. Each company now defines its roles with a level per area, and
  `knowledge` must not call `networks` while it answers.
- **Decision:**
  - The role card and the matrix live in `networks` (`networks.roles`, `role_area_levels`, `area_visibility`).
    A cell is one of `read < propose < write < decide < owner`; each includes the ones before. There is no
    denial: no cell, no access. Each area has a level of visibility: `invisible`, `discoverable` (stored, and
    treated as `invisible` for now) or `open`.
  - **The matrix is the union of two sources.** What the area configuration already says (owner, an audience
    that is a role, `internal`, `public`) is not copied into the tables: it is read from the area every time.
    The tables hold only what the admin set on a role (and the birth template of a role, as data on its row).
    So nothing has to be kept in step with `manage_areas`, a release that does not know the matrix cannot make
    it stale, and an untouched network behaves exactly as before.
  - `LoadNetworkConfig` sends the role cells (template rules expanded over the current areas) and the
    visibility levels beside the areas and actors. `NetworkConfig` parses them and `ConfigAccessControl` reads
    them from the handle of the scope: the same road as the rest of the configuration, no hot call.
  - A level `decide` or `owner` decides for people only; agents still decide only by delegation.
  - A cell, set or given by a template, is read by whoever holds the role, people and agents. So granting
    `role:reader` or `role:member` to an agent opens every internal area to it, although `internal` by itself
    lets in people only.
  - A visibility set on an area rules over what its configuration implies, until it is unset or until
    `manage_areas` changes the audience of the area (the latest word wins).
  - `role` cannot lower or remove what the area configuration or a template grants (that would be a denial):
    it says which tool changes it.
- **Consequences:** `steward` gives no cell (it never decided). Product decision, closed on 2026-12-18:
  the steward does not start deciding or reading by being steward; it stays as it is today. Removing a cell is immediate on the next call.
  `network.json` exports carry the areas and actors, not the role cells or the visibility set; and a rollback to
  the previous release ignores both, so an area restricted only with `role` would be read again as its
  configuration says.
- **Update, 2026-12-18 (SPRINT-029, sub-areas, person ∩ key, `propose`/`write`):**
  - *Two layers, one calculation each.* `networks` (`Roles.Domain.Matrix`) computes role × area: a cell never
    goes above the parent's level (the parent's read by every person or everybody counts), a sub-area without
    a cell inherits the parent's cells unless it closes itself, a restricted visibility reaches the sub-areas
    and an `open` under a non-open parent is dropped. It is computed on read: nothing is rewritten and no
    migration is needed; a stored cell above its parent counts as the parent's until the parent is raised.
    `knowledge` (`Shared.Domain.EffectiveLevel`) computes actor × area from that and the area, and is what
    `ConfigAccessControl` and every use case that needs `propose` or `write` ask.
  - *What the area configuration names is not capped and its owners are not inherited:* it is the area's
    own declaration, and inheriting a parent's owner would change who decides.
  - *Who the area configuration lets in has `write`,* which is what that door gave before; a cell only limits
    who has no other door (there is no denial). So a `reader` cell does not stop a person from proposing in an
    `internal` area. Making the audience mean `read` is an open product decision.
  - *Key layer.* A key with no capability that writes is capped to `read` for its member (`Composition`,
    `acting:`). `can_decide?` is not capped: the tools already ask for the capability.
  - *Needs `propose`:* propose, ingest, move, pointer propose and revise, skill publish, document deposit.
    *Needs `write`:* direct publication, work create, entity create/update/link/unlink, graph link, pointer
    update. Disputes, gap reports, handoffs and subscriptions stay with reading.
  - *Rollback:* the previous release applies cells without these caps.

## ADR-066: Role assignments have an end date and a reason, history and admin locks

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-030; plan `plans/2026-12-17-roles-permissions.md`)
- **Context:** A member can hold catalog roles with no end date and no record of who granted or revoked them. A
  consultant must enter for three months and leave by themselves, the network must never be left without an
  admin role, and granting `role:admin` must stay visible to the auditor without a double confirmation.
- **Decision:**
  - Each membership rows keep `roles` (the ids, as before) plus `role_until` and `role_reason` JSON maps per
    role: no extra query on the access path, and existing roles (no `until`) never expire. The append-only
    history `role_assignment_history` keeps, with `network_id` first and row level security, one row per
    grant, revoke and expiry: member (`actor_id`), `role_id`, `action`, `by`, `reason`, `until`, `at` and an
    optional `request_id` (unique per network for idempotency).
  - `Networks.Memberships.Application.GrantRole` and `RevokeRole` are the use cases behind
    `manage_members grant_role`/`revoke_role` (idempotent per `requestId`). `until` is an optional future ISO
    8601 date-time; `reason` is at most 500 characters and mandatory to grant `role:admin`. Granting a role
    already in force or revoking one not held changes nothing. `UpdateMember` keeps its `roles`/`add_roles`/
    `remove_roles` API (with an optional `reason`, mandatory when it adds `role:admin`) and writes the same
    history and events for the roles it changes; a role that enters through it starts with no stale end date
    or reason.
  - **Expiry without a sweep:** every read of the roles in force (`LoadNetworkConfig`, `ResolveMember`,
    listings, role holders, `CatalogAdmin.usage`) filters through `Membership.active_roles/2` with the clock
    of the network, so at `until` the role stops applying even if no process runs. `ExpiryTicker` (GenServer
    ticking with `Process.send_after`, `ExpireRoles` use case in a task while a transaction holds
    `pg_try_advisory_xact_lock` (SPRINT-051), interval configured in `config :networks` and 0 in tests) only removes
    the expired roles, closes their history as `expired` (`by: "system"`, `at: until`, keeping the grant
    reason) and publishes `networks.role.expired.v1`. The web subscriber `RoleExpiredNotifier` consumes that
    outbox event and e-mails the member through `Mail` (when mail is configured, like document notices);
    `PubSubRelay` broadcasts it and `NetScope` puts a notice in the member's open screen, so the member is
    told by e-mail and in the live session. Re-running it is a no-op; a failure leaves access closed.
  - **Admin locks on `role:admin`:** the network never loses every active `role:admin` holder that outlasts
    its expiries. Revoking `role:admin` from the last admin, taking it from oneself without another admin
    that does not expire, or leaving none after `UpdateMember` or `RemoveMember`, is refused as `last_admin`
    (`:self`, `:revoking`, `:removing`). Granting `role:admin` with `until` is refused (`:expiring`) unless
    another active `role:admin` holder is permanent or ends later. Archiving `role:admin` is always refused
    (`admin_role_protected`). Granting `role:admin` needs a reason and is recorded as an event, visible to
    the auditor in the history with who granted it and why; no double confirmation is asked.
  - **Events with ids only:** `networks.role.granted.v1` and `networks.role.revoked.v1` carry `network_id`,
    `role_id`, `actor_id` (the member) and `by` (who did it); `networks.role.expired.v1` carries
    `network_id`, `role_id`, `actor_id`. The reason and the end date stay in the history, never in the payload.
    Payload fixtures are frozen in `apps/networks_contracts/test/fixtures/events`.
- **Consequences:** Calls without `until`/`reason` keep working; the migration is expand only (two nullable
  columns and one new table); rolling back drops them and the previous release reads roles with no end as
  before. The access path adds no query; testing expiry needs a controllable clock. `role:admin` cannot be
  archived at all; `role delete_role` remains governed by the catalog rules.

## ADR-067: Effective permissions are explained and changes are previewed over the one EffectiveLevel calculation

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-031; plan `plans/2026-12-17-roles-permissions.md`)
- **Context:** The admin needs to ask by MCP why somebody sees or cannot do something in each area and what
  a role change would do before applying it, without creating a second calculation that could drift from
  the access path and without leaking the existence of an invisible area.
- **Decision:**
  - `networks` exposes a read-only snapshot of the role model (`Roles.Application.AccessModel`): areas,
    roles (archived included), stored cells and visibility, memberships with their end dates, open
    invitations and the network clock. It writes nothing and publishes no events.
  - The web composes the snapshot into the `NetworkConfig` of the network and asks
    `Knowledge.Shared.Domain.EffectiveLevel` for every level. `EffectiveLevel.effective/3` returns the same
    calculation as `level/3` with its layers (person sources and key ceiling); `level/3` is its `level`.
    `TejenteWeb.Roles.Effective` and `.Preview` have no calculation of their own.
  - `role effective` explains per area the level (`none`, `read`, `propose`, `write`, `decide`, `owner`),
    visibility, whether it is visible and why (role and its end date, inheritance, expired roles, the API
    key cap). The admin may ask about any member; a member only itself (an agent key also its own key) and
    another subject or an area it cannot see is `not_found`; an invisible area is never named to a non-admin.
    It pages with `limit` ≤ 20, `nextCursor` and `total`.
  - `role preview` accepts `update_role` (matrix and visibility), `grant_role`, `revoke_role` and
    `archive_role`, simulates them on copies of the snapshot, and returns `gains` and `losses` by member and
    area with levels before and after plus the `locks` that would refuse the change (`last_admin`,
    `admin_role_protected`, `role_in_use`). It is admin only.
  - Both actions require `networks.role.read`, write nothing, publish no events and are audited as
    administration reads through `ToolKit.admin_call`. Their descriptions, help, hints and input errors are
    in English, and the `role` help carries the startup use cases.
- **Consequences:** No migration, new permission or event. Applying a change and asking `effective` again
  matches what `preview` promised because both call `EffectiveLevel`; the explanation cannot diverge from
  the access path. Previewing a change does not validate concurrency: it reads a snapshot, so applying after
  other changes still runs the use case's own checks and locks.

## ADR-068: A discoverable area is a door: it exists, it says who owns it, and it never shows its content

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-032; plan `plans/2026-12-17-discoverable-permissions.md`)
- **Amends:** ADR-025 (visibility on writes) and ADR-047 (visibility), only for the `discoverable` level; the
  `invisible` and `open` levels of ADR-065 do not change.
- **Context:** Without a permission on an area an actor does not know it exists, so they cannot even ask for
  what they need. But telling them that the area exists and holds something about their question is itself a
  disclosure: it can reveal that a delicate question has an answer. The owner of each area, not the system
  and never the one who asks, has to decide how much that area shows of itself (work `work_84380c3e-…`,
  Laura and Ricardo, 2026-12-17). ADR-025 answered `area_not_found` for everything an actor cannot see;
  SPRINT-028 stored the three levels and treated `discoverable` as `invisible`.
- **Decision:**
  - **Three levels, set by the owner.** `invisible` (it does not exist for who has no permission),
    `discoverable` (it exists as a door) and `open` (it is read). The owner of the area (a person holding
    its owner role, or the agent key acting for them) and the admin of the network set it with `manage_areas`
    action `update` and the field `visibility`, which travels alone in the call; who asks cannot change it.
    `manage_areas` keeps its permission and this one change no longer needs the admin flag. A sub-area is
    never more open than its parent (SPRINT-029). The change is kept in the history with who, when, why
    and what changed; nothing is published, no migration and no new event.
  - **Setting it is not an oracle.** To whoever is neither the admin of the network nor the owner of the
    area, an area they do not own does not exist: the permission is decided before the area is answered, so
    the refusal is the same one, with the same words and without naming the owner, whether the area is there
    or not. Only the admin is told that an area does not exist. (Without this, `manage_areas` would confirm
    that an invisible area exists and who owns it.)
  - **The door in `search`.** When the question is not answered by what the actor can read and a claim of
    a `discoverable` area it cannot read would have been the answer for an actor who could read it — the
    same retrieval fused the same way, the same `states` and `scope`, the same cut at `limit`, `active` and
    at `answer_threshold` by meaning — the answer carries `doors` apart from `results`: one entry
    per area, at most, with `area`, its description when it has one, `owner`, `visibility: "discoverable"`
    and a fixed notice. `guidance` says, in English, that there is knowledge the actor cannot read, that it
    must not guess it, and that it can leave a gap for that owner (`report_gap` with `suggestedArea`) or ask
    the person who owns the area for access. The door is not a result, does not change `answered` or
    `outcome` and is not a gap; the retrieval is the existing one restricted to those areas and nothing new
    is stored.
  - **What a door never says.** No text, no excerpt, no claim id, no score, no count of claims, no type, no
    state and no date of anything. Only the area, its owner and that there is something. A question that has
    nothing to do with the area opens no door.
  - **Invisible stays invisible.** No door, no hint, no difference of shape or of text against a network that
    never had that knowledge; an invisible sub-area under a discoverable parent answers exactly as if nothing
    existed there, so the parent cannot be deduced by comparison.
  - **Directed gap.** `report_gap` takes `suggestedArea` of a `discoverable` area the actor cannot read and
    assigns the gap to it; it reaches its owner through the review queue and its totals like any other gap
    (a gap queues no notice: that is what every gap does), and the answer to who asked only confirms the
    gap, the area and whom it is assigned to — never whether the question was already there nor how many
    asked it, which would say how much that area knows. The answer for an area the actor reads does not
    change. An invisible area is refused as before and an area is never inferred from a claim the actor
    cannot read.
  - **Area views.** `list_areas`, and any view of areas any member sees, lists the discoverable areas the
    actor cannot read as doors (name, description, owner, marked `discoverable`, no counts, no policy, no
    content). Invisible areas are not listed, and an invisible root answers the same as one that does not
    exist.
  - **Everything else inherits the level of its area.** Entities, pointers and works of an area the actor
    cannot read never appear in `entities`, in `related` or in any other output, and they open no door by
    themselves: a door comes from claims.
  - **No new permission to read a door** (it is part of `search`); `manage_areas` keeps its own. The
    descriptions, `help`, `hints` and the input errors name the field and the right way (ADR-049).
- **Consequences:** A search answer gains an optional `doors` list and may gain a `guidance` it did not have
  when the question was answered; with no discoverable area every existing call answers as before. The door
  is a disclosure channel by design: what it may say is a closed list, the level is the owner's decision, and
  the governed access request (SPRINT-033) is what turns the offered "ask for access" into a workflow. The
  history of a visibility change is a row of `networks.role_history` attributed to the owner role of the
  area, since there is no table of area history in `networks` and adding one would mean a migration.

## ADR-069: Access to a discoverable area is asked, decided and granted for a time, as one more source of the level

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-033; plan `plans/2026-12-17-discoverable-permissions.md`)
- **Context:** A door (ADR-068) says that an area exists and who owns it. Asking for access was left to talking
  to that person. The work asks for a governed request with a record of who, what for and until when, and
  temporary access, without opening a second path to decide what somebody may read.
- **Decision:**
  - A module `access_requests` in `knowledge` with two aggregates: the request and the grant. The grant belongs
    to the person; an agent uses it inside what its key allows.
  - The grant is one more source of `EffectiveLevel`. The current grants travel in the `NetworkConfig` the
    composition root builds, and `ConfigAccessControl` drops those whose `until` passed, comparing with the
    clock of the network on every check. No sweep closes access; a periodic process only closes the record.
  - A grant covers the area and the sub-areas that do not close themselves, the same notion the role matrix
    uses (RP14): a narrower audience or a visibility of its own set by hand. `networks` sends which areas are
    closed by hand beside the applied visibility. Claims keep their own audience.
  - `decide` takes `areq_` one by one. Revoking is an action of the tool `access`, since `decide` has no verb
    for it and the sprint asks for one intention per tool.
  - The queue and the totals carry `access` only when there is something to show.
- **Consequences:** Two new tables (expand). A network configuration loaded before a grant or a revocation
  keeps its view until it is loaded again: every MCP request loads it, a web screen loads it when mounted, as
  it already does with roles. The end of a grant does not depend on reloading.

## ADR-070: A sender replaces a handoff nobody has taken, explicitly

**Context.** Handoffs about the same thing piled up in an inbox: three about one work in ten minutes, and the recipient could not tell which one counted.

**Decision.** `send` takes `supersedes`, the id of an earlier handoff of the same actor (not the same key: two agents of one person may replace each other's), to the same `to` and about the same anchor, with no acknowledgement and no reply of the recipient. The earlier one is kept in the new status `superseded` with the id of the new one; the recipient stops listing and counting it, the sender still sees it. Once acknowledged or answered it is a conversation and cannot be replaced. Nothing is replaced on its own: a `send` without `supersedes` goes out and answers with what is pending on the same anchor (`pendingOnSameAnchor`). The check and both writes happen in the transaction of the new handoff, reading the earlier row again with its lock, so an acknowledgement at the same time either wins or finds it replaced. The replaced message still counts for HO7. `history` accepts the id of a handoff, for its two sides only (HO2) and with `knowledge.handoff.read` (without it the answer is the `not_found` of an id that does not exist): area histories do not carry handoffs. The `knowledge.handoff` event channel also tells the recipient that a handoff was replaced (`HandoffSuperseded`).

**Consequences.** No migration: handoffs are objects in `data` and the new fields default to nil. `status` gains a value and `handoff_sent` in Actividad can read as replaced. Replacing several at once, or another recipient's or anchor's, is out of scope.

## ADR-071: What an actor cannot read changes none of the answers it gets

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-034; plan `plans/2026-12-17-discoverable-permissions.md`)
- **Context:** The acceptance of the discoverable permissions work (`work_84380c3e-…`) compared, tool by tool,
  networks that differ only in what the asking actor cannot read. Results, errors and counts were hidden, but
  their effects were not: the rank of a visible claim moved with hidden ones, a repeated question joined a gap
  of a hidden area, `history`, `subscribe` and `decide` answered differently for a hidden area than for a
  missing one, the questions others asked about hidden knowledge showed in `explore`, and a claim for a role
  the actor lacks was counted by `list_areas`.
- **Decision:**
  - **Ranking only over what is read.** `search` ranks only claims the actor sees, and restricts both
    retrievals to the areas they read when they do not read them all (`Context.readable_areas/3`). The same
    restriction for document evidence, the answer to a question and the area inferred for a gap. Ties of the
    two indexes are broken by insertion order.
  - **Gaps.** `report_gap`, `search`, `explore` and `expect_questions` never join a gap of an area the actor
    does not read: the question gets its own, as if that gap did not exist. `report_gap` naming a door as
    `suggestedArea` still joins the gap of that door (its answer is the same either way, DS6).
  - **Errors.** A hidden claim, dispute, gap or skill version given to `decide` is `not_found` for who neither
    sees it nor decides on it; `history` of an area and a `subscribe` by question over areas the actor does
    not see are `area_not_found`, the auditor excepted in `history`.
  - **The graph.** `trace`, `neighbours` and `paths` leave out the claims of an area the actor does not read
    (invisible or a door): not counted, not a `hidden-N`, and nothing is reached through them. `history` does
    not tell a link with one and names none (the auditor excepted). Hidden claims of an area the actor reads
    are counted as before (decided by Ricardo, 2026-12-18; amends ADR-011, TH2, MC8, MC10).
  - **What others asked** (decided by Ricardo, 2026-12-18). Who does not read every area sees in `explore`
    their own questions and, of others', only those the network answers for them. No decision looks at
    claims they do not read, nor at what a stored search of another says it found. It is decided once per
    group of equal questions, heaviest first and for at most 50 groups. The signals taken from the outcome
    of a search (`likely_gaps`, weak questions, the use behind `answerable`) are their own searches.
  - **Ingest.** The gap an import meets for a claim is one the importer may meet.
  - **Counts.** `list_areas` and `likely_gaps` count only the claims the actor sees.
- **Consequences:** For who reads everything, nothing changes. A partial reader can get other scores than
  before. The owner of a hidden or door area no longer collects, on their own gap, who asked the same without
  naming the area: that question becomes a gap of its own. A permanent battery
  (`mcp/no_leak_test.exs`) fails when a new tool is not in it.
- **Also:** an owner who does not read every area no longer sees as weak or predicted signals what others
  searched and did not get answered; the gaps a search registers by itself still reach their queue. A popular
  question of others below the 50 heaviest groups is not shown to a partial reader.
- **Left as specified:** merge still shows hidden claims of a cycle as `(hidden)` (ME1), and the screens of
  impact, link preview and area links keep their counts of hidden claims. So does the number of dependents
  of each item of the review queue (`ListPending`, `dependents/2`), which counts those of areas not read.

## ADR-072: `pending` is a read model made of sources, apart from `whoami`

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-035; plan `plans/2026-12-17-pending.md`)
- **Context:** Handoffs were used as a tray for everything, and an agent had to look in five places
  (`inbox`, `explore to_review`, gaps, works, custody) to know what waited for it
  (`work_f3e1d1ba-9cfc-4cfa-bf2f-96b7d48aab48`).
- **Decision:** A new read-only tool, one intention (`claim_b6f5a277…`), in a module `pending` of `knowledge`.
  Each kind of pending thing is a `PendingSource`: it gives items (`type`, `id`, `area`, `since`, `urgency`,
  `expires_at`, what it covers) for an actor and a key, describes only those of the page served and declares
  the events that change them. The use case knows no source by name: they are registered in `Sources`. A
  pure board drops what another item covers (a work and its assignment handoff are one), filters, orders
  (blocks, expires, age), counts and pages. Who decides, who sees and what waits for a key are the rules of
  `ReviewQueue`, `Handoff.pending?` and `Document.pending?`, not copies. Nothing is stored (SPRINT-036 adds
  the tray).
- **Handoffs** (decided by Ricardo, 2026-12-18). Replies not acknowledged to handoffs the caller sent are
  listed too, as `inbox` and `whoami` count them (HO4). What the caller sent and nobody answered is not.
- **Who gains the permission.** `knowledge.pending.read` is part of the read profile. API keys with a stored
  list do not gain it. Existing OAuth connections with the `read` or `write` scope do, since their
  permissions come from the scopes on every request, and so do `full` keys, which follow their owner. API
  keys made with the read profile before this now show as custom.
- **Consequences:** Totals are exact and computed on every call, so the cost grows with the network until
  SPRINT-036. A source whose permission the key lacks is not run and does not appear in the totals.


## ADR-073: `pending` reads a tray per agent key, kept from the event log

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-036; plan `plans/2026-12-17-pending.md`)
- **Context:** `pending` is called on every connection and read the tables of five kinds of things each time
  (ADR-072). Decided by Ricardo (2026-12-17, work `work_f3e1d1ba-9cfc-4cfa-bf2f-96b7d48aab48`): a tray per
  agent key, kept by events by one OTP process per network, rebuildable from the tables; the actions that
  close check against the source, never the tray; no RabbitMQ, Kafka or Oban.
- **Where the events come from.** The sprint said "consumer of the outbox", but what the sources follow
  (`HandoffSent`, `ProposalCreated`, `WorkAssigned`…) are the domain events of `knowledge.events`, which the
  outbox does not carry (it holds integration events only). Publishing them there would need new events. So
  a trigger on `knowledge.events` leaves one row per event, in the same transaction, in the queue
  `knowledge.pending_changes`: the same transactional outbox shape, at-least-once, with neither the bus, the
  event format nor any use case changed. A process per network applies the queue and drops what it applied;
  it is woken by the existing channel `tejente_events` and polls every 5 s.
- **Applying a change.** A tray computes again every source that declares one of the types that changed, and
  replaces their rows. Idempotent by construction and equal to a rebuild; the cost of a write is paid in the
  background and grows with the keys that have a tray and the size of the network.
- **Trays.** Three tenant tables (`pending_trays`, `pending_items`, `pending_changes`), ids and metadata only,
  no text. A key has a tray from its first `pending`: that call reads the tables and asks for it. The tray
  keeps the actor, key name, offered keys, permissions and ceiling of the key, so it is computed without the
  key being there. The tray of an actor that left is removed.
- **What no event tells.** A tray carries a fingerprint of what its items depend on besides the tables (roles,
  seen areas and their default audience, what the actor decides and may share, what the key holds) and the
  next instant at which they change by time (a handoff ends, a claim enters the warning, a share of a
  document lapses). When either does not hold, or changes have waited more than 30 s,
  `pending` reads the tables and asks for the tray again.
- **Who can change what a handoff is about.** The handoff source follows, besides its own events, those of
  every kind of anchor (claim, document, gap, work, skill, area, access request) and `EntityDeleted`.
- **A tray that fails to build** is left not ready without waking its process: the next poll or change of
  the network tries again. A rebuild has 120 s.
- **Serving.** The items of the page are read again, one object each: one gone or no longer seen is dropped
  from the list and the totals. `summary` is served from the tray alone, so for the instant before a change is
  applied it may count what has just closed. What is not on the page is not read again.
- **Check and rebuild.** The scheduler process `pending_verify` compares each tray with a rebuild once an hour,
  repairs a difference and tells it (`[:knowledge, :pending, :drift]`). `Rebuild` works per key and per
  network; the operator runs the latter from `/outbox`, which shows the trays of each network and their delay.
- **Consequences:** Migration expand only; the release can be rolled back by going back to reading the tables.
  A release without the process leaves the queue growing. A tray of a revoked key is never read again but is
  still kept up to date.

## ADR-074: Skills, access and pointers join `pending`, and a person sees the sum of their agents

- **Date:** 2026-12-18
- **Status:** Accepted (SPRINT-037; plan `plans/2026-12-17-pending.md`)
- **Context:** Third cut of `work_f3e1d1ba-9cfc-4cfa-bf2f-96b7d48aab48`: outdated skills, access requests and
  pointers wait for somebody too, and a person wants the sum of what waits for their agents. Decided by
  Ricardo (2026-12-17): `pending` tells of an outdated skill, and the panel shows the list as «Today», read only.
- **Sources.** `skill_update` (per key: what it reported installed against what its channel offers, as
  `Tracking` counts delays, a retired version included while another is offered), `access` (pending requests of
  the areas the actor decides, never its own) and `pointer` (proposals and changes of instructions to approve,
  and active pointers broken or stale; there is no «about to lapse» for pointers, so none is listed).
- **One matter, one item.** The notice the network sends about a skill or a pointer, and the gap a pointer's
  unanswered problem opened, are covered by the item. The notices are not retired (decided apart).
- **Changes no event tells.** Cancelling an access request and an agent saying what it has emit no domain
  event. Instead of new events (they would show in histories) or of reading those tables to fingerprint a tray
  (`summary` reads no source table, PN18), their use cases leave a line in `knowledge.pending_changes`, in their
  transaction: the same queue the trigger fills. The freshness of pointers is in the fingerprint and what
  goes stale by the clock in `next_change/2`.
- **Today.** Computed on reading, per agent, with each key's permissions and ceiling: from its tray when it is
  up to date and nothing waits to be applied, every item read again; else from the sources. It asks for no tray
  and writes nothing. Matters are merged across agents. It describes 20 items of each type and counts all.
  It is reached from Decidir; the four sections of the menu stay.
- **`byType`** of `pending` writes its keys as the types are named (`skill_update`), not in camel case.
- **Consequences:** No migration. The fingerprint changes, so every tray built before is rebuilt on first use,
  with the new sources. The release can be rolled back: the old one computes another fingerprint and reads the
  tables instead of those trays; its hourly check may fail on a tray holding a `skill_update` item until that
  tray is rebuilt (the first `pending` of its key, or the next change of the network).

## ADR-075: The release declares a budget of database connections

- **Date:** 2026-12-19
- **Status:** Accepted (SPRINT-050; decided by Ricardo on 2026-12-19: PgBouncer plus an explicit budget)
- **Context:** Each repo of each node opened `POOL_SIZE` (10) connections, 30 at rest, with nothing relating
  them to the server. A rolling deploy doubles that while the old container still serves, and the Postgres of
  Coolify keeps the default `max_connections` of 100.
- **Decision.** PgBouncer in transaction mode will own the connections to Postgres (a later sprint), and the
  release owns its budget now:
  - `TEJENTE_POOL_BUDGET` (default 30) is the total of the process; `TEJENTE_POOL_KNOWLEDGE`, `TEJENTE_POOL_ACCOUNTS` and
    `TEJENTE_POOL_NETWORKS` are the shares. Those not set split what is left by one set of weights (4, 2, 2), in
    `Shared.PoolBudget`. A sum above the budget, or a context left with none, stops the start.
  - The networks share, set or derived, must be at least 2 (SPRINT-051): the expiry sweep holds one connection
    for its lock transaction and works on another.
  - With `TEJENTE_DB_MAX_CONNECTIONS`, `budget × (1 + TEJENTE_DEPLOY_OVERLAP)` (overlap 1 by default) must fit or the
    start fails; without it the start logs a warning.
  - `TEJENTE_START_POOLS=0`, set by `bin/migrate`, starts no repo nor anything that needs one.
  - `EventBus.Release.migrate/0` uses one connection per repo. Ecto's migration lock needs two, so a session
    advisory lock on that connection replaces it.
  - The tests take their pools from the same weights with the server's `max_connections` (100 if not said).
  - The web suite is split in as many processes as fit in that server (`Shared.PoolBudget.test_partitions/1`,
    2 with 100): `scripts/verify.sh` computes it and the CI matrix, one job and one Postgres per partition,
    is checked against it (SPRINT-054).
  - `POOL_SIZE` is no longer read in production.
- **Discarded:** one repo in `shared` for the three contexts: it breaks the migrations per context, the
  boundaries and RLS, and it plans no budget.
- **Consequences:** By default the shares are 15, 8 and 7 instead of 10, 10 and 10. The budget counts pools
  only: the `LISTEN` connections of the notifiers (five today) are on top of it. The migration needs a session with
  Postgres, so behind a pooler in transaction mode `bin/migrate` has to connect directly or through a session
  pool. No schema change: the release can be rolled back.

## ADR-076: People and their roles are managed with `member` and `role`, and the old member tools are gone

- **Date:** 2026-12-19
- **Status:** Accepted (SPRINT-040; work `work_4704045c-…`). Supersedes the tool names of ADR-035 and ADR-044.
- **Context:** `list_members` and `manage_members` split one subject by who may call it, mixed people with the
  role catalog (which `role` already keeps) and left no way to read one member.
- **Decision.**
  - `member` has `list`, `get`, `invite`, `update`, `remove`, `resend_invitation`, `revoke_invitation` and
    `settings`. `list` and `get` need `networks.member.read`; the rest `networks.member.manage`.
  - `list` and `get` answer two views. Anybody gets the directory: name, actor id, kind, roles, agents and the
    e-mail only if the network shows it. An admin of the network whose key also holds
    `networks.member.manage` gets the administration view. The view is chosen on every call from both, never
    from an argument. Neither view carries user ids, tokens or hashes.
  - `role assign` and `unassign` are `grant_role` and `revoke_role`, with the same permission
    (`networks.member.manage`, not `networks.role.write`), rules and locks. So the `role` tool is listed to a
    key that reads the role cards **or** manages members; each action still checks its own permission.
  - `create_role`, `update_role` and `delete_role` are `role create`, `update` and `archive`. Deleting a role
    stays in the web.
  - Retired at once, with no deprecation period.
- **Consequences:** An incompatible change of the MCP API: a client that calls the old tools stops working.
  `member` is annotated as destructive as a whole, although `list` and `get` only read. No migration.

## ADR-077: Accounts, resets and agents over MCP, and a removal revokes the agents of that network

- **Date:** 2026-12-19
- **Status:** Accepted (SPRINT-041; work `work_4704045c-…`).
- **Context:** An admin could create accounts, reset passwords and revoke agents only in the web. Removing a
  member left their keys and connections alive: refused while they were not a member, and usable again if they
  came back.
- **Decision.**
  - `member create` and `reset_password` and the new tool `agent_key` (`list`, `revoke`) use `AccountsAdmin` and
    `AgentsAdmin`, the same composition as the screens. Both need `networks.member.manage`; no new permission.
  - The edge requires the membership `admin` flag itself, because the composition also lets the instance admin in
    and a key may hold what its owner holds.
  - The temporary password is in one answer only. Nothing stores it, so there is no idempotent replay:
    `requestId` is required by the tool and a repeated `create` answers `already_created`, pointing to
    `reset_password`.
  - A removal goes through `AgentsAdmin.remove_member`: check, remove, then revoke that network's keys and
    connections with the admin's revocation use cases, so each is recorded (`accounts.agent.revoked_by_admin.v1`).
    `RevokeUserApiKeys` stays for the reset, which covers every network.
  - What the accounts composition does in the name of a key names the person behind it, not the key.
  - `reason` of `agent_key revoke` and `member remove` is accepted and not stored until the admin log.
- **Security rules added in review.**
  - `ResetPassword` without `reset_password_any` refuses an account that holds any role beyond the default
    ones. Without it a network admin, even through a scoped key, joined the instance admin by e-mail and reset
    their password. It covers the web and MCP.
  - `member reset_password` refuses the account of the person behind the key. The web screen does not change.
  - An account that joins with `AccountsAdmin.create` loses the keys and connections it still had for that
    network (left by removals made before this rule), revoked before the membership exists.
- **Open risk (needs a product decision).** An account that belongs to no network can be joined by the admin of
  any network who knows its e-mail, and then reset, which takes over the account. Not solved here. Joining by
  other paths (accepting an invitation, the instance admin adding a member) does not revoke old agents.
- **Discarded:** a subscriber of `MemberRemoved`: its payload is frozen and has no user id.
- **Consequences:** The removal and the revocation are not one transaction. If the second fails, the person has
  already lost access (not a member) and the admin can revoke what is left, listed without an owner, with
  `agent_key` or the Agentes tab. No migration, no new event.

## ADR-078: The admin log is a table of `networks`, written with the change

- **Date:** 2026-12-19
- **Status:** Accepted (SPRINT-042; work `work_4704045c-…`).
- **Context:** An admin call left a `Logger` line only, and no event says who removed or changed a member, or why.
  The payloads of the events are frozen.
- **Decision.**
  - `networks.admin_log` (RLS, `network_id` first, expand only), a module `AdminLog` of `networks`. The use cases
    of `networks` write their entry through the port inside their own transaction: MCP, web and any later edge
    are covered by going through the use case.
  - A password reset and a revoked agent happen in `accounts`, which publishes a new event
    (`accounts.network_admin.acted.v1`) in its transaction; a subscriber of `networks` writes it once (`entry_id`).
    Delivery is at least once and asynchronous, so these two show up a moment later.
  - `accounts` never asks who is who in a network: the web gives the actor ids with the call, read before a
    removal so that the person can still be named.
  - An entry has ids and metadata only: role ids, invitation and agent ids, flag values, the names of the changed
    fields. Never an e-mail, a display name, a password, a key or a token.
  - `UpdateMember` called only with `add_roles` or `remove_roles` (the role screen) is `role.assigned` or
    `role.unassigned`; any other change is `member.updated`.
  - `actorId` of `admin_log list` matches who did it or on whom. It needs `networks.member.manage`; no new
    permission.
  - A reset with `revokeAgents` is one `password.reset` entry with `agentsRevoked`, and no `agent.revoked` per key or
    connection. That covers the agents of every network, so an instance admin's reset also disconnects agents of
    networks whose log says nothing. The flag records that the revocation was asked for: the entry is published with
    the reset and the revocation runs right after it, so if that fails the call errors and the entry still says so.
  - Nothing edits or deletes an entry, and deleting a network keeps its entries.
- **Discarded:** subscribers of the membership events (they carry neither author nor reason, and would need new
  events for every action); a log in `knowledge`; reading the log from the outbox (pruned after 30 days).
- **Consequences:** One additive migration and one new event; no frozen payload changes. Not recorded: what
  happened before this release, changes of areas, of the role catalog and of the other network settings (the role
  catalog keeps its own history), and what the person does with their own agents or password. `reason` is free
  text written by an admin: the server cannot know whether they typed a secret in it. Events of `accounts`
  published by the previous release during a rolling deploy add no entry. No screen, export or purge. Known limit: a role
  whose end date has passed but that the sweep has not closed yet is dropped from the stored roles when a member
  update rewrites them, so it gets no `role.expired` entry.

## ADR-079: A work is claimed by one agent key under a lease

**Context.** A work named only a member, and `in_progress` reserved nothing: two agents of one person running
in a loop could take the same work.

**Decision.** Each assignment may name an agent (`%{id, name}`), with the rule of the handoffs (ADR-046): it
restricts which key starts the work while that agent is offered. A work keeps a claim (`actor`, key, expiry) and
its `lease_minutes` (5 to 10080, 60 by default) in the data of the work, so no migration is needed. A key claims
by moving the work to `in_progress` or by acknowledging its assignment handoff (no other handoff claims); its
updates renew the lease while it lasts, and after it the key takes the work again. A claim records whether its key
was offered when it took the work: it is revoked only if it was and is not now, since a key never offered is not
one that is no longer offered. A call that asks for a state is checked against the claim as it was, so a key that
does not hold the work cannot release and take it at once. Who is not assigned is held by the agent of the work
only while its owner offers it (the edge passes what the members offer). The
web is the person: it is never refused and takes no claim. Expiry is read, not written: no scheduler job moves
the work back to `open`; `pending` names the expiry as its next change (`next_change/2`) so the prepared tray is
read again. A claim that changes no state leaves a `WorkClaimed` note in the queue of the trays, not an event.

**Consequences.** A refusal is possible on `update` and `close` for agent keys (`work_claimed`, `work_reserved`).
A work saved with these fields does not load in an earlier release: the codec refuses unknown fields of a
struct, so going back needs those fields removed from `knowledge.work_items.data`.


## ADR-080: The workflow of an area is its own aggregate, a versioned matrix of phases its owner approves

**Context.** Work that repeats in an area goes through the same steps and hands. Agents need to read those steps,
and what they read is followed, so a template is a channel of instructions for them (like a pointer or a skill).

**Decision.** A module `workflows` of `knowledge` with `Workflow` (one per area: proposed or active) and
`WorkflowVersion` (the whole template: name, description, phases). Not an entity type: it needs versions and
approval. Every change is a whole new version, `pending` until `decide` (`wfv_…`) by the owner of the area, one
by one; the highest approved version rules and one waits at a time, as with pointer revisions (ADR-061). The
phases form a graph from the first one: `next` or a yes/no branch, no cycles; only a `blockedExit` goes back,
to a phase that leads to it. Phases point at each other by name, unique in a version. Validation is pure
(`Workflows.Domain.Phases`); whether a person or role exists is asked through `AccessControl` (`role?/2`: in the
catalog, held by a member or named by an area), with the catalog of the network carried in `NetworkConfig`. The
tool is `workflow` (`list`, `get`, `create`, `update`, `archive`), with its own capabilities, and `pending` gains
a source. A workflow chains plain works and does not replace them: cases, works and the advance are SPRINT-062.

**Consequences.** The two capabilities are implicit for every person and part of the `read` and `write` presets
(`workflow.read` in both, `workflow.write` in `write`): a stored API key keeps its list and does not gain them, while a
`full` key and an existing OAuth `read` or `write` connection do, with no new consent. Two ways of working in an
area need two subareas. A version already approved is not checked
again: a responsible who later leaves stays named until the next version, which is refused until it is fixed.
Events carry the name and the version number, never the phases.

## ADR-081: A case is its own aggregate; a phase is a plain work and closing it advances the case

**Context.** ADR-080 left templates. A run of one needs to create the work of each phase and hand it on without
a scheduler, and agents already work with `work`, its claims (ADR-079) and handoffs.

**Decision.** A module `cases` of `knowledge` with `Case` (name, workflow, the version it was born with, current
phase, steps, attachments, history). The next phase is a pure function (`Cases.Domain.Flow`) of the phases of
that version, the outcome and the yes/no answer. `work close` asks a port of the work domain (`CaseClosing`,
implemented by `cases`) before doing anything and advances inside its unit of work, so the work, the case and
the next work are one transaction; a unique key on case, phase and visit backs it. Handoffs go after it, as
for any assignment, from whoever closed. A phase work is a plain work: its case, phase, visit and role are
columns beside `data`, not fields of it. A role work is assigned to whoever takes it. Approval is the
capability `knowledge.claim.decide` of the key, told to the use case by the edge and refused by default. A
responsible that no longer exists or cannot see the area stalls the case and the owner of the area is told; an
approval of a template does not check responsibles again, so this is where it is caught.

**Consequences.** `work close` of a phase work can refuse (`approval_required`, `branch_required`). The starter
is the author of every phase work, so may close and reassign them. A stalled case, or one whose phase was
closed `rejected` or `obsolete`, has no way on yet but `case-cancel`. Migrations are additive: an earlier
release ignores the columns and the table and loads phase works as plain works (role works as unassigned);
their history kind `approved` shows there as a generic change.

## ADR-082: A late or blocked phase work has a route, and one sweep finds the late ones

**Context.** ADR-081 advances a case only by closing works. A phase nobody finishes, or one that is blocked, stayed
where it was with nothing to say so.

**Decision.** The work of a phase copies `expected_time` and keeps `expected_at` (set when it is taken) and
`late_at` (the due instant already told) in columns beside `data`, like the case key (ADR-081). One scheduler
process, `case_overdue` (`Cases.Application.SweepLate`), marks the late ones; the template chooses `onOverdue`:
`notify` or, for a role phase, `reopen`. Late is read by the clock, so `pending` and `case-get` do not wait for the
sweep. A blocked phase takes one of two routes: `blockedExit`, a phase (rescue or an earlier one), which closes the
blocked work as `obsolete` and opens the target as a new visit in the transaction of the update; or
`blockedHandoff`, a person or role, which leaves the work blocked and sends a handoff. A separate field, so
`blockedExit` keeps its type. A phase with neither stays blocked and is the owner's: a notice in the
transaction of the block (`CaseBlocked`) and a handoff after it. Leaving an approval phase by its exit is closing its work, so it needs
`knowledge.claim.decide` as any close of it does (WF16). The work port of ADR-081 (`CaseClosing`) gains the block.

**Consequences.** `work update` to `blocked` can refuse (`approval_required`) and can end the work it blocks.
Migrations are additive: an earlier release ignores the columns. A
template version saved with `onOverdue: reopen` or `blockedHandoff` does not load in an earlier release (the codec
refuses unknown fields), so the store writes those two fields only when set.

**Note (SPRINT-124).** `CaseBlocked` is written on every block of the current phase work, not only when the
phase has no route: it carries `phase`, `reason`, `route` (`exit`, `handoff` or `none`) and, for an exit, the
phase it goes to, and with an exit it comes before `CaseAdvanced` or `CaseStalled`. The notice and the handoffs
do not change. Events stored before carry only `phase`, and the cases blocked before are not written again. The
MCP event `knowledge.workflow` tells it, without the reason (MC37).

**Note (SPRINT-143).** `workflow phase-times` (WF79–WF85) tells where the cases of a workflow lose their time from
what is already stored: the steps of the case and the history of the work of each visit. Nothing computed is kept
and nothing new is written. A visit is shared among waiting, in progress and blocked only when the changes of
state of its work lead from `open` to the state it has; otherwise it is said to be unknown. Blocks and delays come
from the work, and from the history of the case, by the name of the phase and the earlier ones, only when the work
is gone or unreadable, so they are never counted twice. It shows no person, case or work: it measures the process.
Percentiles are nearest rank, with 5 times for a median and 10 for a 90th percentile. The cases are filtered in the
store over the existing index on network, area and state, with workflow, version and dates read from the columns
and `data`: no migration. Beyond 2,000 cases it refuses, since figures over part of them would mislead.

## ADR-083: The network skill has no area, keeps its text in its versions and is governed by admins

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-065; exception to ADR-058
- **Context:** Every network needs one skill that teaches its agents to use it, whatever areas they see. ADR-058
  puts every skill in an area: the owner is the area's, visibility is the area's and the package is a custody
  document of that area.

### Decision

- **A skill of kind `system`**, at most one per network. It is visible to every member and agent key with
  `knowledge.skill.read` and it is governed (`retire`, `archive`, `reactivate`, install counts) only by an
  administrator of the network: the membership `admin` flag, which the edge now carries in the actors of the
  network configuration. Owners of areas have no say.
- **A reserved area value `_network`** stands for "no area" in storage and locks. Area ids are slugs that start
  with a letter or a digit, so no area can take it. Views and events carry no area.
- **The text lives in the version** (`package.text`, with its sha256), because custody needs an area.
- **`publish` cannot reach it:** a publication with its name is refused. Versions are born `approved`; who
  creates them is SPRINT-066 and SPRINT-067.
- **Storage:** a `kind` column in `knowledge.skills` (default `area`) and a partial unique index over the network
  for `system` rows. Expand only.

### Consequences

- Readers that filter by area never return it by accident: they ask the store for it (`SkillStore.system/1`).
- It has no level, audience or follow-up. Handoffs cannot be anchored to it, and `pending` does not list its
  delays until SPRINT-068.
- The object of an area skill is stored without `kind` (ADR-081) and takes the default when read, so an earlier
  release reads it and a rolling deploy is safe.
- Rolling back to a release without this leaves the column unused. Once a network has a system skill (SPRINT-066),
  a release older than this one cannot read its row in the follow-up pass, which reads every area.

## ADR-084: The network skill is born with the network and follows the core of the release

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-066; builds on ADR-083
- **Context:** Every network, new or existing, needs its `<network>-net` skill without anyone publishing it, a
  release that improves the text must reach every network, and what a network wrote for itself (house rules,
  SPRINT-067) must survive that.

### Decision

- **The core is a file of the release** (`apps/tejente_knowledge/priv/skills/network_skill_core.md`, the draft in
  custody `document_f1ef3b30-…` copied byte for byte), embedded when compiling, with a **core number** and an
  **`important` flag** per core in `Skills.Domain.NetworkSkill`. Changing the template means a new number: the
  byte fixture fails until then.
- **The version keeps `core` and `house_rules`** in its package beside the text. The next one takes the rules of
  the offered version, so a release never overwrites them.
- **One use case, `EnsureSystemSkill`**: render and publish an `approved` version only when the text differs from
  the offered one. It takes the lock of `{network, _network}`, so two nodes publish one version. A new core bumps
  the minor, anything else the patch. It runs on `NetworkCreated` (`TejenteWeb.NetworkSkillSubscriber`) and, for
  every active network, in a task at boot after the endpoint is up (the address may come from it). Nothing is
  called outside the database inside the transaction, and a failure is logged and never stops the node.
- **The name** is `<network id>-net`, cut to 64 characters. When an area skill already holds it, the system skill
  is `<network id>-net-2` (the next free number) and the area skill is left as it is. Once created it never changes.
- **What a release does not undo:** an archived skill gets no version; a release with an older core than one
  published writes nothing (rolling deploys do not flap); a core the administrator retired is not published
  again; when every version is retired only a new core publishes one.

### Consequences

- A rename or a new description reaches the text the next time the skill is ensured (the next boot; SPRINT-067
  also renders when it edits the house rules), not at once.
- A suspended network is skipped (TN5) and gets the skill at the first boot after it resumes.
- **Deploy order:** the SPRINT-065 release must be fully deployed, every node, before the release with this one
  creates system skills, and **rolling back past SPRINT-065 is unsafe** once a network has one.


## ADR-085: An agent sets up the network skill by itself, and admins change only its house rules

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-067; builds on ADR-083 and ADR-084
- **Context:** The house rules are instructions to every agent of the network: the most sensitive channel of the
  product. An agent that knows nothing must be able to get the skill, and its person must be able to say no.

### Decision

- **`skill setup`** takes no argument, needs `knowledge.skill.read` and delivers the latest approved `stable` version
  as `install` does, with how to verify and `report` it and a suggested line for `CLAUDE.md` / `AGENTS.md`.
- **`skill setup-update`** publishes directly, with `confirm: true`, a patch version with the same core and new house
  rules. No second approval (two layers approved: core from the release, rules from the admin); the way back is
  `retire`.
- **Two gates:** the new permission `knowledge.skill.govern` at the delivery edge (in no `read` or `write` preset
  and no implicit capability), and the membership `admin` flag in the use case.
- **A network admin needs no account role to delegate it** (orchestrator, 2026-12-20): in a real deployment only the
  global role `admin` holds it, so a network admin may add it to a custom key of its network (key screen and key
  creation, `config :tejente_accounts, ... network_admin_permissions`). The owner's roles do not cap it on a custom
  key, because the use case checks the membership flag on every call. A `full` key follows the roles only, and OAuth
  gains nothing. `knowledge.entity.trust` does not change.
- **The rules are checked** against the union of the forbidden data of every area (they reach everyone) and against
  patterns of secrets; size is limited, and control and invisible characters
  (zero width, bidi, the Unicode tag block) are refused.
- **Only the core of the release is rendered:** when the offered version has another core (a newer release, or the
  current core retired) `setup-update` refuses instead of bringing back or dropping a core.
- **A retired rules change stays retired:** versions made by `setup-update` with other rules are marked
  `rules_change`; when nothing is offered, a new core takes the newest rules that are not those of a retired change.
- **A refusal is its own table** (`knowledge.skill_refusals`, one row per skill and agent): an earlier release does
  not read it, so no stored struct changes shape.

### Consequences

The migration only adds a table. `rules_change` is a key of the package map, which earlier releases read and ignore.
Audit: the version keeps who published it, its notes name the key, and `SkillVersionApproved` is stored.

## ADR-086: `whoami` suggests the network skill and `pending` tells that it is behind

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-068; builds on ADR-083, ADR-084 and ADR-085
- **Context:** An agent has to learn that the network skill exists, or that it carries an old one, without the
  network waking anybody and without nagging who said no.

### Decision

- **`whoami` carries `networkSkill`** for a key with `knowledge.skill.read`, read by one read-only use case
  (`DiscoverSetup`: a few reads, no transaction). The instruction is a suggestion: installing always needs the
  person's yes. A failure of that read is logged and `whoami` answers without it.
- **A refusal silences it** until a core marked `important`, newer than the refused one and not newer than the
  offered one, is offered. House rules change no core.
- **A later successful `report` of the network skill removes this key's refusal** (orchestrator, 2026-12-20): the
  agent has it, so the no is over. A `trial` report and `setup` alone do not.
- **`pending` lists the delay** of the network skill with the other skills, with no area. It states what the key
  carries, so a refusal does not hide it. No version of the network skill sends handoffs (`SkillStore` events only
  feed the trays).

### Consequences

No migration and no event payload changes: a refusal is deleted from its own table (ADR-085). A release that
marks a core `important` marks it in `Skills.Domain.NetworkSkill`.

## ADR-087: A stuck case is resumed by hand, and `pending` lists it

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-064; ends the "no way on" consequence of ADR-081
- **Context:** A case stays `open` with nothing to do when the next phase has nobody to do it (stalled) or its
  phase work was closed `rejected` or `obsolete`. The only way on was `case-cancel`, which loses its history.

### Decision

- **`workflow case-resume`**, by who decides in the area (delegates included, the starter only if they do).
  It opens a new visit of the stuck phase after checking its responsible again. Resuming is never automatic.
- **One pure function says what is stuck** (`Case.stuck_phase/1`): an open case that is stalled, or whose last
  step is closed. `case-resume` and `pending` use it. Every path that closes the current phase work records it
  on the step (`work close`, a blocked exit); `case-cancel` ends the case.
- **A second resume is not an error.** The history entry `resumed` keeps the work it opened; while that work is
  the open one of the case, another request answers `already_resumed` and writes nothing. It is decided on the
  case re-read under the area lock, so the unique key on case, phase and visit is never reached.
- **The handoff goes after the transaction** and its request id is the caller's with `:resume`, so it never
  collides with that of the `case-start` of the same request id.
- **`pending` lists stuck cases** (type `case`, last in the order) to who decides in the area with a key that
  reads workflows and works, as `case-get` asks. The handoff that told the owner of a stall stays an item of
  its own.
- **The fingerprint of a tray includes the types of the release**, so a tray built by another release is
  built again instead of being served without the new type.

### Consequences

- No migration. `CaseResumed` is a new event with ids and the phase name.
- **Earlier releases:** the codec creates atoms from stored names, so they load a case that holds `resumed`;
  `case-get` returns the entry as it is, the panel shows it as a generic change, and closing the new work
  advances as usual. A tray with a `case` item is not served by them (its fingerprint differs) and they can
  read its type (`:case` exists in every release). During a rolling deploy both releases rebuild the trays of
  the keys they serve; they are derived copies.
- The case keeps its version and responsible: if a named person left for good, it can only be cancelled.

## ADR-088: Phase works are filtered by the phase name of the template, on the work and not on the handoff

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-069
- **Context:** A specialised agent (planner, implementer) needs only the works of its phase. The handoff of a
  phase is not a reliable mark: none is sent when who closed the previous phase is responsible for the next one,
  and its sender can reply in the thread. A phase work already keeps `phase` beside it, written only by the system.

### Decision

- **`work search` and `pending` take `phase`** and filter works, never handoffs. In `pending` only `work` items
  can have a phase, so no other type is listed.
- **The phase name of the approved template is the contract**: the whole name, ignoring case and accents, with
  the normalisation of the text of `work search` (`Work.same_phase?/2`). There is no label field and no filter
  by template: there is one workflow per area, so area and phase identify it.
- **`pending` resolves the works of the phase when it is read** and filters where types and area are filtered,
  so a stored tray and the direct read agree. No column and no migration.

### Consequences

- Renaming a phase in a new version stops matching the old name, with no error, and open cases keep the old one.
- `pending` with `phase` reads the standing works of the areas the actor sees, also when it answers from a tray.
- The network skill core says it (core 2, not `important`).

## ADR-089: Paged lists answer up to 100 per page, and refuse what is out of range

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-070; replaces the page maximums of ADR-042
  (`list_claims`), the role tool, `pending`, the admin log, the agent keys and custody
- **Context:** An agent needed many calls to read a list (20 or 50 a page), some lists cut a bigger `limit`
  without saying so, and two had no cursor nor total.

### Decision

- **Maximum 100 in every paged list** (PG1), `limit` optional, each default unchanged. Out of range is
  refused naming the range, never cut.
- **Every paged list answers `total` and `next_cursor`** (PG2). `handoff inbox` and `list_imports` gain a cursor
  with the sort key of the last item, as `work search` has.
- **`search` gets no cursor** and stays at 50: it is an answer ranked by relevance, and paging it could skip or
  repeat results.
- **`member list` stays without pages** and no network configures the maximum.

### Consequences

- Higher maximums and new fields are additive. A `limit` that was silently cut before is now refused.
- A page of 100 works carries 100 full descriptions: it happens only when asked.
- `admin_log` counts its matches with a second query, and `list_imports` reads all the jobs of the network
  (no longer the last 200). No migration.

## ADR-090: Pictures of workflows and cases are drawn by the server, on demand, with `resvg`

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-071
- **Context:** An agent wants to send a person a picture of a workflow or of a case through any channel. Agents
  draw them badly and differently each time, and the web panel's SVG (WF32) is styled with CSS and needs a
  session.

### Decision

- **The SVG is written by hand in Elixir** (`TejenteWeb.Diagrams`), no diagram library, styles inline, and turned
  into PNG by the Hex package `resvg` (`~> 0.6`), a precompiled Rust NIF: no Rust toolchain to build, x86_64 and
  arm64 artifacts.
- **Fonts are committed** (Archivo static TTF 400, 500 and 700, OFL, `apps/tejente_web/priv/diagrams/fonts`) and
  system fonts are skipped. The font database is built once. Their widths are read from the files to wrap text.
- **The NIF does not run on dirty schedulers**, so at most 2 renders run at a time (DG8) and the size is capped:
  8000 pixels a side, 16 million pixels (DG7). Measured on an Apple arm64 laptop: a workflow of 30 phases with
  long texts, 1321×7999 px, about 250 ms; the largest case (the same, every phase reached ten times, 100
  attachments), 1081×7999 px, about 240 ms.
- **Nothing is stored or cached.** The link (`GET /n/:network/diagrams/:token`) is signed for 5 minutes and
  renders on open. The token names network, user, actor, calling key, diagram and language; membership, the key
  and its current permissions, and what it sees, are checked again (DG10).
- **The picture never says more than the key may read:** titles of attachments take the read capability of their
  kind, and names of people `networks.member.read` (DG4).
- **The image reply carries no structured content**, since a client that shows it may leave the image out.

### Consequences

- A crash in the NIF takes the node down; a render holds a scheduler for up to a few hundred milliseconds.
- The link is a bearer secret for 5 minutes: whoever has it sees the picture. As for the other signed links,
  the request log of the server writes its path with the token hidden (R12); a proxy in front may log it whole.
- Building the release downloads the NIF from the releases of the package on GitHub, checked against its
  checksum file.
- Scripts other than Latin do not render.

### Extended by SPRINT-072 (area map and pending)

- The pictures of the map of areas and of pending are not a new tool: `list_areas` and `pending` take
  `action: "diagram"`, and answer through the same renderer, limiter and signed link (DG13).
- The open works of the map are counted by the store in one grouped query (`WorkStore.count_by_area/3`), only for
  the areas the caller reads and only when the key reads works (DG15).
- The pending picture is drawn from the same `Pending` use case as the tool, with the views of the items so that
  its labels follow `language`; it is one page of 100 at most (DG16).
- The link carries the filters of the call (`root`, `depth`, `types`, `area`, `phase`) signed, not encrypted:
  a phase name can be read in it by whoever holds the link, as the ids can; the request log of the server hides
  the token (R12).
- In a map that does not fit at twice its size, long texts are cut and, at the last step, descriptions and the
  areas past the first 90 are left out, and the picture says so.

## ADR-091: Custody limits and link lifetimes are the installation's, and a refusal says how to upload

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-073; builds on ADR-043
- **Context:** The default limit was 10 MB and the link lifetimes were fixed. An agent that sent a file in base64
  got a bare 413 and did not know that the signed upload link exists.

### Decision

- **Four variables**, read and validated once in `config/runtime.exs` (`Settings.custody/1`), in every
  environment but `test`: `TEJENTE_CUSTODY_DEFAULT_MB` (25), `TEJENTE_CUSTODY_MAX_MB` (25, at most 100),
  `TEJENTE_UPLOAD_LINK_SECONDS` (1800) and `TEJENTE_DOWNLOAD_LINK_SECONDS` (900). MB is 1,000,000 bytes. An
  invalid value stops the start and is named; a default above the maximum is invalid, so lowering the maximum
  below 25 needs the default too.
- **The maximum is a ceiling** over every area: the effective limit is the lower of the area's `maxBytes` (or the
  default) and the maximum. `manage_areas` refuses a higher one at the edge; one already stored stays valid and
  counts as the maximum.
- **One source**: the core reads it from `Deps.default_config/0`, and so do the upload route, the `size` of the
  `custody` schema in `tools/list` and the messages. That `maximum` is added when the list is answered, because
  the router builds its schemas when it compiles; `custody` itself refuses a larger `size`, with a message that
  says more than a schema error.
- **The limits of an MCP call do not change.** A request that announces more than 1 MiB is refused (the default of
  `Phantom.Plug`, found while implementing: it applies before the 15 MB of the parser and the 10 MiB of a
  base64 file, so in practice a file in a call is at most about 780 KB). The three refusals name their limit and
  the way by link; the 413 is a JSON-RPC error with `id: null`, because the body was not read.
- The network skill core is number 3 (ADR-084): it says to use the link for anything that is not small text.

### Consequences

- The default goes from 10 MiB to 25,000,000 bytes, and an area set above the maximum keeps less than it said.
- A link is checked when its request starts. A longer life means a longer time in which a leaked link, or one of
  a key revoked after it was made, can be used: membership and permissions of the person are checked again, the
  key is not.
- A file is held whole in memory and encrypted there; `docs/FILE_UPLOADS.md` gives the theoretical cost, not
  measured. Larger files go in parts and are streamed (ADR-092, SPRINT-074); the figures for files up to the
  part size still hold.

## ADR-092: Large files go up in parts, are sealed in authenticated blocks and are streamed

- **Date:** 2026-12-20
- **Status:** Accepted (2026-12-20), by the sprint SPRINT-074; builds on ADR-043 and ADR-091
- **Context:** A file was held whole in memory (read, hashed, sealed, read back), so ADR-091 stopped the maximum
  at 100 MB, and one request carried it, so the proxy limits of a request (Traefik 60 s, Cloudflare 100 MB)
  bounded the file.

### Decision

- **Parts.** A `deposit` without content whose `size` is above the part size (`TEJENTE_CUSTODY_CHUNK_MB`, 25, at
  most 100 because Cloudflare takes 100 MB a request) answers `partUrl`, `completeUrl`, `partSize` and `parts`
  (`TEJENTE_CHUNKED_LINK_SECONDS`, 7200 s). `PUT .../uploads/<token>/parts/<n>` sends each part (exactly the part
  size, the last one what is left; a part may be sent again) and `POST .../uploads/<token>/complete` completes.
  A repeat of the completion answers the same document (200); one at the same time is refused (409). A size up to
  the part size keeps the single-use link; with the defaults nothing goes in parts. `TEJENTE_CUSTODY_MAX_MB`
  accepts up to 1024.
- **Block format of the vault.** Flagged `"format": "blocks-v1"` in the `.json` record; a record without it is the
  single-block format and is read as before. The `.bin` is the header `"TJVB"`, the version (1) and the block
  size (4 bytes), then blocks of 1 MiB of plaintext (the last one up to 1 MiB, an empty file is one empty last
  block): ciphertext and a 16-byte GCM tag. Each file has its own random 256-bit key, wrapped with the key of the
  network exactly as before. The nonce of a block is its index and the associated data is the ref, the index and
  one byte that says whether it is the last block: a block moved, repeated, taken from another file or another
  key does not open, a file that loses its last block or has bytes added does not open. The master key and the
  derivation of the key of a network are not changed.
- **`put/3` keeps the single-block format** (text, base64 files, `ingest`): blocks appear only in files that
  arrived in parts.
- **Staging.** Each part is written as it arrives to `<network>/.stage/<upload>/<n>.part` in the same block format,
  with a key derived by HMAC-SHA256 from the network key, the upload, the part number and a random 16-byte salt
  stored in the file: writing a part again uses another key, so no nonce repeats. The upload id is derived from
  the network, the acting member and the request id, so two members who choose the same `requestId` do not share
  parts. Completing reads the parts in order, hashes and seals them into the vault in one pass; if the sha256 is
  not the announced one nothing is stored and the parts stay. Parts are removed after completing and by a sweep
  (`expire_documents`, and when a part starts) after the link life plus ten minutes. A failed write (a full disk
  answers 507) removes what it wrote.
- **Download** is streamed block by block. The first block is opened before the headers go. `get/2` returns a file
  of blocks whole only up to 25,000,000 bytes (otherwise nil); `ingest` with a `documentId` refuses a file above
  25,000,000 bytes (`ingest_max_bytes`) naming the limit.
- **Concurrency.** At most `TEJENTE_CUSTODY_CONCURRENT_TRANSFERS` (2) large transfers (a part, a completion, the
  download of a file above the part size) run at once; another answers `503 busy` with `Retry-After: 5`, before
  anything is read or recorded.
- **The link for parts** is checked at each use: the person is a member, the key is alive and may write documents,
  the area takes the file and the size is within the maximum. The old links (upload, download) are unchanged.

### Consequences

- **A release without this code cannot open a file stored in blocks**: it reads the whole `.bin` as
  `iv <> tag <> ciphertext`, fails to authenticate and raises "cannot be opened". Files stored before open in both.
  Do not roll back past this release while files in blocks exist.
- Completing needs room for the parts and the sealed file at once (`2 × size`).
- Memory of a transfer by parts is a few blocks, not the file.
- A person reviews this before it merges: it changes how files are stored.

## ADR-093: The MCP input converter follows the tool schemas

- **Date:** 2026-12-21
- **Status:** Accepted (2026-12-21), by the sprint SPRINT-079; refines ADR-049 and ADR-053
- **Context:** `ToolKit` kept two hand written lists, the keys a tool input may carry and the values of the
  enums it turns into atoms, next to the schemas `Schemas` advertises. They drifted: `explore` advertised
  `list: pointers` and `list: pointer_revisions`, `ReviewQueue` supports both, and the converter answered
  "has an unknown value", so an agent could not page them.

### Decision

- **Derived, not listed.** `ToolKit` reads the schemas at compile time: the keys are every property name of
  every tool schema (nested ones too), snake cased; the values are the enum values of the fields it converts
  to atoms. A value or field added to a schema needs no change in `ToolKit`.
- **What no schema declares** stays in a short list apart (`@undeclared_keys`), with a comment on who needs it.
- **No atom from user text.** The atoms exist when `ToolKit` compiles; an input outside them is still
  `unknown argument` or `has an unknown value`.
- **Guards.** A test converts every advertised enum value of those fields; another fails when a schema field
  appears in no action of its `help` entry (the `decide` entry lacked `channel`, `level`, `audience` and
  `deadline` in `approve`).
- `tools/list` does not change.

## ADR-094: A link is a version of a document in custody, marked as a link

- **Date:** 2026-12-21
- **Status:** Accepted (2026-12-21), by the sprint SPRINT-075; refines ADR-043
- **Context:** A person needs to share a web or application address with somebody else as they share a file.
  A `url` tool would duplicate the visibility, the notices and the governance of `custody`, and a pointer is
  for what is governed (a destination entity, an approval). The user decided, with Muse, 2026-12-20, that
  `custody` carries it.

### Decision

- **One more form of `deposit`.** `url` replaces `text` and `file`. The address is kept in the vault like any
  content (so retention, shredding and sharing do not change) in a version marked `link: true`; the mark is set
  only by `url`, never by a file or its media type (`text/uri-list`). Versions stored before have no mark and are files.
- **Same document rules.** The same address in the same area is the same document; a new address for the same
  `documentId` is a new version. The version `name` is the address, and so the default title. The size and file
  type rules of an area do not apply.
- **`description`** is a new optional field of the document (any form of deposit, at most 2000 characters). It lives
  in the document object, which is stored whole in `data` (Codec): old rows decode with the default `nil`, so there
  is **no migration** and no event payload changes (`DocumentDeposited` keeps `version` and `sha256`).
- **Addresses are checked by a pure function** of the domain (`Documents.Domain.Address`). Refused: empty, a
  control character or space, more than 2000 characters, no scheme, `javascript:`, `data:`, `file:`, `vbscript:`,
  `blob:`, a user or password, `http(s)` without a host. `https`, `http` and application links are admitted.
- **The server never requests the address:** no title, no favicon, no liveness check (no SSRF surface).
- **`get`** returns `link`, `url` and `description` instead of bytes, records the download and keeps the
  instruction that it is data: the address is not to be opened or followed because of what it says.
- **Outside `search` and `ingest`.** A link has no fragments; `ingest` of its `documentId` is refused
  (`link_not_ingestable`); a signed download link of a link is refused.
- **The screen** shows it as text, never clickable, with no download button.
- Tokens inside an address are not detected: the tool description says not to keep them.

### Consequences

- `tools/list` changes: `deposit` has two new arguments, `url` and `description`; no tool is added.
- Rolling back to a release without this code is not safe once a document has been written with it: the store
  decodes a document with `struct!`, so the new `description` key raises on those rows in the older release (the
  `link` mark inside a version is harmless). Roll forward, or restore the rows, instead of rolling back.

## ADR-095: A guard keeps the store contract suite complete

- **Date:** 2026-12-21
- **Status:** Accepted (2026-12-21), by the sprint SPRINT-076; completes ADR-020
- **Context:** The contract suite (ADR-020) checks that the in-memory doubles behave as the Ecto adapters, but
  nothing said which port methods it covers. Pending trays, work, handoffs, access requests, documents and
  access control had a double and no contract, and a double drifted before (ADR-047, `AccessControl`).

### Decision

- **One suite, split by port.** `test/support/contracts/` holds one module per port or small group; the
  adapter test files `use` them. Test names do not change.
- **A guard test** (`contract_coverage_test.exs`) reads `behaviour_info(:callbacks)` of every port of
  `Stores.postgres()`, plus `AccessControl` and `AreaRegistry`, and the calls of the suite (`a.d.<port>.<fun>`,
  also through a variable bound to the port). It fails on a callback neither called nor exempt, and on an
  exempt entry that is covered, unknown or without a reason. The exempt list lives next to it.
- **Exempt for good:** `closing` and `destinations` are not data stores (`clock` is not exempt: the suite already calls it, and the guard rejects an exempt entry that is covered). **Exempt as pending:** what
  SPRINT-077 and SPRINT-078 cover, naming the sprint; each one removes its entries when it adds the contract.
- **A contract asserts what the port documents:** results, filters, order where documented, replace on save,
  rollback and isolation between networks. Row locks stay in the PostgreSQL-only tests.
- **Ecto is the reference.** On a divergence the double is fixed; a comment stays where a double must differ.
- **`AccessControl` and `AreaRegistry`** are compared with `ConfigAccessControl` and `ConfigAreaRegistry`
  built from the same network configuration.

## ADR-096: A tool is defined in one module

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22), by the sprints SPRINT-080 and SPRINT-081; refines ADR-053
- **Context:** What a client is told about a tool was in three large files: its input schema in
  `Mcp.Schemas`, its description in `Mcp.Router` and its `help` entry in `Mcp.Help.Catalog`. Adding or
  changing an action meant editing all three.

### Decision

- **One module per tool,** `Mcp.Definitions.<Tool>`, with plain functions: `schema/0`, `description/0` and
  `help/0` (with its examples). No DSL, macro or generator.
- **Shared helpers** are in two modules: `Definitions.Fields` (the fields of a schema) and
  `Definitions.Entry` (the shape of a `help` entry and the ids of the examples).
- **`Definitions.modules/0` is the list of tools.** `Definitions.input/1` and `Definitions.entries/0` read
  schemas and `help` entries through it. `Mcp.Schemas` and `Mcp.Help.Catalog` no longer exist: ADRs before
  this one name them.
- **The router still registers each tool,** with its annotations (`read_only`, `destructive`, ...) and the
  order of `tools/list`, and takes description and schema from the module.
- **The code that runs a tool does not move** (`Mcp.Tools` and its modules, `Mcp.Hints`).

### Consequences

- A new tool is a module, its line in the list and its `tool(...)` call in the router; a test (MC25) fails
  when one of them is missing.
- A new or changed action of a tool is made in its module and in the code that runs it.
- `tools/list` and `help` do not change.

## ADR-097: A tool with several actions refuses the fields of another action

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22), by the sprint SPRINT-083; extends ADR-049 (input errors) and uses the
  `help` entries of ADR-053 and ADR-096
- **Context:** The schema of a tool is the union of the fields of its actions, so a field of another action
  was accepted and ignored: `work search` with `state` answered every state, and the agent believed it had
  filtered.

### Decision

- **The fields of an action are the ones its `help` entry lists,** required and optional. There is no second
  list: `Mcp.Input` reads the entry. A field the code reads is listed; a field it ignores is not.
- **`requestId` is accepted in every action** of a tool that has it: an agent may send it with a read.
- **Refused, not ignored,** as `invalid_input`, with the closest field of the action or the actions the field
  belongs to; `Mcp.Hints` adds the way out where the generic sentence is not enough.
- **An unknown or missing action keeps its error,** and a tool without actions is untouched.
- **`pending` and `list_areas`** have one action value, `diagram`: their entry lists the call without action
  as an action with no name.
- **The level is the action.** Fields that depend on a second selector (`entity types` `op`, `role preview`
  `change`) or on the target (`reason`, `channel`, `level`, `audience` and `deadline` in `decide approve`;
  `reason` in `manage_areas update` without `visibility`) are listed together, and the use case decides: one
  that does not apply there is still accepted and ignored.
- **`tools/list` does not change.**

### Consequences

- A new field of an action must be added to its `help` entry, or the call is refused.
- A client that sent a field its action ignored now gets an error.
- `decide close_gap` never used `reason`: `pending` no longer asks for it in `closesWith`.

## ADR-098: The page is the unit of citation

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22), by the sprint SPRINT-084; extends ADR-015 and ADR-026 (documents) and
  keeps the excerpt check of ADR-015
- **Context:** A segment of up to `segmentChars` was one model call and one fragment, and a claim pointed to
  the fragment at the position of its segment, wherever its excerpt was. A document with pages (PDF, next
  sprint) must be cited by page. No reader gives pages yet.

### Decision

- **The page is the unit of citation, the segment the unit of reading.** With pages, a segment holds its
  `parts` (`page`, `text`) and each part is one fragment with `document_fragments.page`. Its `title` and
  `text` stay as before, so code that knows no parts still reads the job.
- **The page number is the position in the file,** not the printed one.
- **The model reads with context:** the end of the previous segment, the start of the next and the last
  title, about 500 characters, cut at a word, marked as context only. It is document text, so it goes where
  the segment goes (the user message, as plain text, which has no delimiters to escape); the system prompt
  and the version of `extract-claims` do not change.
- **The check is in code, not in the prompt:** an excerpt must start in the segment (it may end in the next
  one). The claim links to every fragment it covers, and `claim_fragments.excerpt` keeps the literal text.
- **Text and Markdown do not change** in cuts, fragment ids, prompts, model calls or links; their links now
  keep the excerpt too.
- **A `pre_extracted` claim is linked to no fragment that has a page:** it was not taken from a segment, so
  the fragment at position 0 would cite a page its excerpt may not be on. Without pages it keeps the link it
  had.

### Consequences

- More fragments, so more embeddings, in a document with pages; about the same model calls.
- A paragraph that a new version moves to another page is embedded again only if the text of its part changes.
- A page longer than `segmentChars` is cut between words; a single word longer than that is cut anyway.
- Pages are joined with a space for the excerpt check, so in text written without spaces (CJK) an excerpt
  across a page boundary is not found and its claim is dropped.
- An excerpt wholly in the following context counts as dropped in that call, even when the next segment
  proposes it: `dropped` can count a statement that was not lost.
- `claim_fragments` now holds document text: the purge of an entity removes the rows of its claims, and
  retiring a document or ending its custody removes its links (EV8).
- Rolling the code back leaves the two columns unused. A job in flight with parts finishes, but links by the
  position of the segment, which is not that of the fragment; no reader gives pages until the next sprint.

## ADR-099: PDFs with text are read by `pdftotext`, in a process of their own

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22), by the sprint SPRINT-085; extends ADR-026 (documents), ADR-043 (custody as
  the source) and ADR-098 (pages). Replaces the "No PDF" of ADR-026
- **Context:** `ingest` read only text and Markdown. Whoever sends a PDF expects proposals that cite its pages,
  and a PDF is a file a stranger may have made. ADR-090 explains why a fault in a NIF takes the node down, which
  is why the reading happens in another process.

### Decision

- **`pdfinfo` and `pdftotext -layout`** of Poppler, behind `DocumentReader` (`PdfReader`). `FileReader` takes
  each media type to its reader, and its list of types is the one `Source`, `Ingest` and the web use. An empty
  or generic media type is told by the extension. One section per page, with its position in the file. No
  password is ever given (so CVE-2026-107705, open in Debian, does not apply). A file that opens without a
  password is read even if it restricts copying.
- **Isolation** (`ProgramRunner`), for every run:
  - an absolute path from the configuration, found once when the node starts; started through a shell with a
    fixed script, the arguments as a list passed by position; the only file name is one the server makes;
  - `env -i`, so no variable of the server reaches the program (only `LANG` and `TMPDIR`);
  - a folder 0700 with the input 0600, removed whatever happens; folders left by a stopped server are removed at
    start, only those with our name whose process is gone, never following a link;
  - time (check 10 s, read 60 s) and output (check 1 MB, read 5 MB) limits on every platform; processor (the
    same seconds) and memory (1 GiB of address space) with `prlimit`, plus `timeout` as a second clock if the
    server dies, **on Linux only**. On macOS (development) processor and memory are not limited;
  - the program leads its own process group, killed on any limit, when it ends and when the process that asked
    dies (a helper process owns the port and the folder, so killing the caller does not orphan it);
  - 2 programs at once per node; a request waits at most 10 s and is then told the server is busy, an import 30 s;
  - `pdftotext -q`, and its error output is thrown away (`/dev/null`, by a shell with a fixed script that
    gets the arguments as positional parameters), so a warning never becomes text of the document nor reaches
    the log. Only the check reads the error output of `pdfinfo`, which says there why it cannot open a file.
    Nothing the programs write is logged or shown.
  - The folders of the running node are swept only once per boot: a restart of the slots leaves them.
- **Checked at the call,** before custody and the queue, with a file sent directly or a document in custody:
  type, `%PDF-` in the first kilobyte, opens without a password, not damaged, at most
  `TEJENTE_INGEST_MAX_PAGES` pages (100: the user lowered it from 200 on 2026-12-22, to be conservative). Keeping without extracting, drafts and `pre_extracted` are not
  checked. A type that is not read is now refused at the call instead of failing in the job.
- **Permanent errors** (type, not text, not a PDF, damaged, password, no text, too many pages or too much text)
  fail the job at the first attempt; the others are retried as before. When a reading failure is final,
  `ImportFailed` is recorded and whoever sent the file is told. Pages without text are skipped, listed in
  `counts.pages_without_text` and in the notice; with no text at all the job fails (probably a scan).
- **Cleaning** (`PageCleaning`, pure): only the first and the last line of a page are candidates to header or
  footer; it needs three pages with text and the line on more than half of them (and three at least); a page
  number is compared by its distance to the position of the page. A word cut by `-` at the end of a line is
  joined when the rest begins in lower case; the hyphen stays when the first part has one, when the file writes
  the word with a hyphen inside a line elsewhere, or before a conjunction. A word cut by a soft hyphen is
  always joined.
- **Everything done to the text in the server is linear in its size**, since the file may be made to be slow
  (under a kilobyte gives a line of 250,000 letters) and no program limit applies there: a line of more than
  500 characters is never a header or footer, a word of more than about 100 is not taken as a compound or a
  cut word, only the first 100,000 lines ending in a hyphen (and as many with one inside) are looked at, and
  cutting into segments neither copies nor measures again the rest of the text.
- **`openSource` gives content only for text** (`text/*`); for the rest, the media type, the document and the
  note to download it from custody, on the web and over MCP.
- `poppler-utils` in the runtime image and in the CI jobs that run tests.

### Consequences

- **Known limit: the program runs as the same system user as the server.** An empty environment does not stop a
  PDF that takes control of the program from reading what that user can read: the vault folder, the release
  files with its cookie and, on Linux, `/proc/<pid>/environ` of the server, with its keys. It also has the
  network. The way to close it is a separate system user or a separate service (container) without the secrets
  and without network, not done here.
- Poppler in Debian trixie has open CVEs without a fix (2026-12-21): the isolation limits the damage, it does
  not remove it.
- Two-column pages may come out mixed with `-layout`, and tables are only kept as far as `-layout` keeps them.
  Not tried with real documents yet.
- Cleaning misses on purpose: a footer of two lines keeps the upper one, headers that alternate between odd and
  even pages stay, a document of one or two pages is not cleaned. A compound cut at the end of a line that the
  file writes nowhere else loses its hyphen.
- A heading repeated on most pages is removed from all of them, also from the first.
- With two columns, a hyphen at the end of the right one may join with the next line of the left one.
- The two slots are shared by the imports and the checks at the call, so `ingest` may answer busy; a request
  that checks a PDF can take up to 20 s when the server is busy.
- A PDF at the 5 MB limit of text (lowered from 20 MB on 2026-12-22) is some 1,250 segments of 4,000
  characters. The job saves all its segments after each one (as for a large text file): measured on the
  development machine, 55 ms a save, a little over a minute in all (269 ms and 22 minutes at 20 MB). It is
  also 1,250 calls to the model, so at a few seconds a call it still takes about an hour and holds back the
  imports behind it. A normal document of 100 pages is around 0.5 MB. Text and Markdown files do not have this
  limit.
- `pdftotext` differs between versions in spacing: tests do not depend on it.
- Rolling the code back refuses PDFs again. No migration.

## ADR-100: CI does not test the same content twice

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22, decided by Ricardo)
- **Context:** Every push of a pull request ran every test. The last commit of a sprint only moves its file in
  `docs/sprints/`, and in 10 pull requests of three days it repeated a suite that was green, 16 to 22 billed
  minutes each time. The first run of each pull request also compiled every dependency in three jobs: GitHub
  lets it read only its own caches and those of its base and default branches, where CI never ran.

### Decision

- **The content is the key.** What CI tests is the tree of `tejente/` and `elixir-ci.yml`, taken from the merge
  commit (`scripts/ci_changes.sh`). The Elixir jobs are skipped when both are the ones of the base branch, or
  when the same key is already green in the pull request. New code in the base gives another key.
- **The marker is written only after `test`, `web-test` and `architecture` pass,** as a cache of the pull
  request, which no other one can read.
- **A pull request to `main` runs everything.**
- **`automerge` spells out the results it accepts:** a skipped job is good only if `changes` passed and said
  there was nothing to test.
- **`cache.yml` compiles the dependencies on `dev`** when the lock changes, and twice a week so the cache does
  not expire.

### Discarded

- Choosing the tests by the apps a change touches: `web` composes every context, so nearly every change needs its
  tests; 4 of 32 pull requests would have saved about 70 seconds each.
- A list of paths: it has to be kept up to date, and it does not see that a commit repeats green content.

### Consequences

- A test must not read files outside `tejente/`: a change there would not run it.
- **Amended (SPRINT-174, ADR-155):** the jobs `fleet` and `fleet-macos` run only in a pull request to `main`, and
  `automerge` and `green` do not wait for them.
- A flaky test that passed is not run again by the last commit.
- A direct push to `dev` is still not tested; the next pull request that changes `tejente/` tests the result.

## ADR-101: A repetition within an import is a citation, not a proposal

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22), by the sprint SPRINT-086; extends ADR-015, ADR-028 (figures and
  negations) and ADR-098 (page as the unit of citation)
- **Context:** `classify` compared only with active claims, and the vector of a proposal waiting for review is
  not in the index, so a rule written on three pages gave three proposals. The web showed no evidence of a
  claim.

### Decision

- **Join only within one import and area, with the present rule for duplicates,** not relaxed: joining too
  much would hide a rule. The first proposal takes the fragments and excerpt of the repetitions.
- **Nothing new is stored.** The vectors of the proposals of the import are kept in memory and calculated
  again when the job resumes; the citations are the existing `claim_fragments` rows. No migration.
- **The state of the first proposal is read in the transaction that writes the citation,** since the model
  calls of a segment leave up to a minute in which it may be decided. It takes the citation while it waits or
  is published and the claim that would show it still says the same from the same document; approved and
  unchanged takes it, rejected, archived or changed again does not, and the repetition goes to another
  proposal that says it or is proposed as any other.
- **A segment run again tells its stored claims by what they say,** never by their place. A candidate with
  the text of a claim the unfinished run had proposed is that claim; failing that, one the rule for
  duplicates calls the same as it, since the model may phrase it otherwise. Only the first candidate takes a
  claim, identical text before other words, and what says it again is a repetition. The stored claim goes on
  with its own text: counted as proposed and linked to the others of its segment, also when the new answer
  no longer says it, so the counts of the job are those of the claims it holds. A candidate in the place of a
  stored claim without being one is not proposed and is counted as dropped: the request id of that place
  answers with the stored claim, as before this sprint (EV12).
- **Citations are read, never copied.** A claim shows those of the document and version its present source
  names; for a change that was approved, those of the absorbed candidate.
- **Who cannot read the document learns nothing from it:** no section, and the count of joined ones goes only
  to the sender, not to the area owners nor into the event payload.
- **`pre_extracted` imports are not joined:** each claim was sent on purpose, with its own links.

### Consequences

- A repetition the model gives once in a call is cited once, at its first place (EV12); two repetitions in
  one fragment are one citation (a link keeps its first excerpt). The pages of an excerpt are worked out when
  it is read, from the neighbouring fragments, so a two-page one shows both wherever it was linked.
- Each new candidate is compared in memory with the proposals of the same area, figures and negations: linear
  per candidate, so quadratic in CPU over an import, and linear in store calls (one read when the job
  starts, one per match and one per citation written). Measured on the development machine with all claims
  different, one area and 1024 dimensions, the comparisons of a whole import take 21 s at 1,250 proposals,
  88 s at 2,500 and 428 s at 5,000. Not optimised.
- A job that resumes embeds the earlier proposals of the import again, each time it resumes.
- A repetition proposed on its own, because what it repeated was refused or decided, gets its phrasings,
  predicted gap and links to the network, but no links to the other claims of its segment.

## ADR-102: The vault may keep its files in S3, with their keys in PostgreSQL

- **Status:** Accepted (2026-12-22), by the sprint SPRINT-087. Builds on ADR-026, ADR-031 and ADR-092; nothing
  changes without `TEJENTE_VAULT_BACKEND=s3`
- **Context:** The vault was a folder of one server. Whoever runs a server may want the files in an S3-compatible
  bucket. On disk each file has a `.json` record with its wrapped key, and removing it is the shred. In a
  bucket that record cannot be removed inside a transaction, and custody shreds while it holds the vault lock
  (no external call while a transaction holds locks).

### Decision

- **Same encryption, records in Postgres.** The bucket only receives what the disk would write (the single-block
  form of `put`, the blocks of `put_stream`), under a random object name. `knowledge.vault_files` has one row
  per file of a network with the wrapped key; deleting it is the shred, part of the caller's transaction.
- **Objects are removed later.** `knowledge.vault_deletions` queues them and `S3Vault.Cleaner` removes them every
  `TEJENTE_JOBS_INTERVAL` (0: not in this node). It is apart from the scheduler, which runs per active network,
  because the objects of a deleted network must go too. The purge of a network's rows queues its objects
  whatever vault is configured.
- **Announce, send, record.** Each write seals to an object of its own and queues it as an upload *before*
  sending it; recording it removes that entry in the same transaction, and only if the job has not taken it
  (an hour without news). So a process that dies leaves nothing for ever, and two writers need no lock: the
  first row wins and the other object is queued.
- **Our own client.** `Infrastructure.S3` signs with Signature Version 4 (checked against the examples AWS
  publishes) and uses `:httpc`, as the rest of the core's HTTP: put, ranged get, delete, multipart and listing,
  nothing else. No dependency added, so the release image needs nothing new. `ex_aws` (with its HTTP client and
  XML parser) and `req_s3` were the alternatives.
- **Memory.** A stream goes up in parts of 8 MiB (S3's minimum is 5) sealed as they arrive, and comes down in
  ranged reads of four blocks of 1 MiB. The hash is checked before the upload is completed.
- **Parts of uploads stay on local disk**, so `TEJENTE_VAULT_DIR` is still required (SPRINT-088; replaced by
  ADR-105).
- **Credentials** live in a configuration struct that hides them when inspected; errors name a status and an S3
  code, never a header.
- **SeaweedFS** is the S3 server of development and CI, pinned (`docker-compose.yml`, `elixir-ci.yml`). Without
  one the tests tagged `:s3` fail; `TEJENTE_TEST_S3=off` leaves them out and says so, and `scripts/verify.sh`
  does not accept it. MinIO is archived and its image cannot be pulled.

### Consequences

- Going back to `disk` does not bring the files back: those written to S3 are not on disk, and what was queued
  stays queued until the vault is on S3 again. Moving an existing disk vault to S3 is SPRINT-089: until then,
  switching leaves the files on disk unreachable.
- A backup of the database now holds the keys, and one without the bucket restores records with no files.
- A process that dies between the start of a multipart upload and noting its id leaves an empty unfinished
  upload in the bucket; a bucket rule that expires unfinished uploads covers it.
- A download that is running when its file is shredded may be cut when the object is removed.
- A part of 8 MiB must go up in 120 s.
- The server tries no connection to S3 at start: a wrong endpoint or credential shows on the first file.

## ADR-103: One-time secrets are encrypted by the sender's browser and kept in the knowledge context

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22), by the sprint SPRINT-090. Extends ADR-043 (custody never keeps a password)
- **Context:** Members need to hand a password or a key to somebody, often outside the network. Custody refuses
  them and whatever goes by chat or mail stays there.

### Decision

- **The browser encrypts.** AES-256-GCM with WebCrypto, a random key and IV per secret, the version and the
  network as additional data. The server receives ciphertext and IV. No JavaScript library.
- **The link is `/s#<network>.<token>.<key>`.** What follows `#` is not sent in requests or referrers. The page
  posts the network and the token in the body (both logs filter `token` and `pin`); the key stays in the
  browser. Only the SHA-256 of the token is stored.
- **The network travels in the link,** so the lookup is an ordinary query under the RLS of that network. No
  table is opened and no instance-wide policy is added. A network id is not secret.
- **The pickup is a plain page, without LiveView:** joining one sends the address of the page to the server,
  fragment included. It has its own script, headers and content security policy.
- **Opening is not reading.** `GET`, mail scanners and previews consume nothing. Reveal is a `POST`, and one
  statement deletes the content and returns it.
- **In the knowledge context,** module `secrets`: it has the RLS per network, the unit of work, the scheduler
  and the purge already. The sender's name and e-mail are composed in the web from networks and accounts.
- **No new permission or capability.** The screens need a signed-in member of the network, who sees and cancels
  only their own; the audit shows everything to the network's administrator, decided in the use case.
  Capabilities would have to be offered to API keys, which have nothing to use them with until there is an MCP
  tool (SPRINT-091).
- **PIN:** the same code and hashing as the sign-in codes (moved to `Tejente.Shared.SixDigitCode`). 3 per
  address and hour, 10 per IP and hour, 10 per secret, 5 attempts each: at most 50 guesses for a secret.
- **One dead answer** for used, expired, cancelled, unknown, of somebody who left and of a suspended network.

### Consequences

- **A server that has been tampered with could serve a page that captures the secret or the key.** The
  encryption protects against reading the database, its backups and the logs, not against whoever controls the
  code the browser runs.
- Without mail there is no second factor: whoever has the link reads it. Both screens say so.
- The link is shown once; neither the sender nor the server can show it again.
- PIN limits are counted per network, not per instance. The IP limit reads `x-forwarded-for`, so it holds only
  behind a proxy that **overwrites** that header with the address it sees; one that appends to what the client
  sent leaves the client's value first, and the limit can be dodged.
- Expired secrets of a suspended network are destroyed when it is resumed (the scheduler runs on active ones).
- Somebody with the link can ask for PINs until the limits, which mails the recipient.

## ADR-104: A requested secret is encrypted by the server, and no agent can read it

- **Date:** 2026-12-22
- **Status:** Accepted (2026-12-22), by the sprint SPRINT-091. Extends ADR-103
- **Context:** A member, or their agent, needs somebody to hand them a password or a key. The person who pastes
  has no account and often no key to encrypt to; the requester is not there when they paste.

### Decision

- **The server encrypts.** AES-256-GCM with a random IV per secret. The key of a network is
  `HMAC-SHA256(vault master key, "knowledge-secrets:v1:" <> network_id)`: the master key of the vault
  (`TEJENTE_VAULT_KEY`), whatever the backend (`disk` or `s3`), in a context of its own that shares no key with
  the vault's files. The network and the secret id are additional data. Without a usable key the request is
  refused and a paste stores nothing: there is no plaintext fallback.
- **A table of its own, `knowledge.secret_requests`** (expand only). During a rolling deploy an old node never
  takes a paste link for a pickup link. The content is there only while the state is `pasted`, and the token
  hash only while it is `waiting`, both held by check constraints. PINs and the audit are those of ADR-103.
- **The link is `/s/paste#<network>.<token>`**, on a plain page without LiveView, with the headers, the content
  security policy and the single dead answer of the pickup. The text travels in a body field, `secret_value`,
  filtered from the logs and taken out of the connection's parameters before the action runs.
- **One paste**, in one statement that needs the request still waiting. The same PIN, hashing and limits as a
  sent secret; the limit per secret holds for the whole life of the request.
- **Reveal is on the signed-in web screen only**, by the member who asked, under the same account. The use case
  asks for a human provenance and the owner's user id, so an API key, an OAuth token, the MCP tools and the JSON
  API have no way in, and neither does the administrator. One statement destroys what is stored and returns it;
  if it cannot be opened (the key changed) the transaction is rolled back and nothing is lost.
- **One lifetime** covers pasting and reading: 24 hours by default, 7 days at most.
- **Without mail** there is no PIN, the e-mail of who must paste is optional, and the page, the screen and the
  audit say that who pastes is not verified.
- **The `secret` tool** has `request`, `list` and `cancel`. `request` answers the paste link once, which only
  lets its holder write. It takes no `requestId`: repeating the answer would mean storing the token. A key
  cancels a send not collected or a request nobody has pasted; a pasted one only the person cancels, on the web.
- **Permissions `knowledge.secret.read` and `knowledge.secret.write`.** Every user holds them implicitly, as the
  rest of `knowledge.*`. They are in neither the read nor the write preset, nor in the `read`, `write`,
  `decide` or `admin` OAuth scopes: a key gets them by choosing them in the custom profile. Two kinds of
  existing connection do gain them, because they follow whatever their owner may do: `full` API keys and OAuth
  connections granted the `full` scope.

### Consequences

- **Here the server can read the secret,** and so can whoever holds the database together with the vault key.
  The pages say it. A secret that the server must not read is a sent one (ADR-103).
- Somebody can ask for a secret to deceive. The paste page names who asks from their account, marks the subject
  as their words (or their agent's) and says to paste only what was expected.
- Without mail whoever holds the paste link can write anything in its place; they cannot read.
- Losing or changing `TEJENTE_VAULT_KEY` makes pasted secrets unreadable until they expire.
- While old and new versions run together, an old node shows the audit screen an action it does not know.
- A retried `request` makes a second request, which can be cancelled.

## ADR-105: With the vault on S3, upload parts are in the bucket and completions are claimed in PostgreSQL

- **Status:** Accepted (2026-12-22), by the sprint SPRINT-088. Extends ADR-092 and ADR-102, and replaces what
  ADR-102 said of the parts
- **Context:** Several servers may answer the same network behind a balancer. The parts of an upload were files
  of one server, and "one completion at a time" was the memory of its `TransferGate`.

### Decision

- **The truth is PostgreSQL, not the listing of the bucket.** `knowledge.vault_parts` has one row per part of an
  upload: its number, the object that holds it, the salt of its key and its size. `knowledge.vault_uploads`
  says when something of the upload was last written and which document it is a new version of.
- **A new object each time.** A part sent again is sealed with a new salt and key into an object with a random
  name; one statement points the row at it and queues the old object. A reader holds the name and salt it read,
  so it never sees two versions mixed, and blocks bound to their position (CU20) refuse a truncated object. The
  replaced object is removed an hour later, so a completion already reading it ends.
- **Announce, send, record,** as ADR-102 does with files. The object of a part is announced when the part
  starts to arrive and the announcement refreshed while it does, so a part whose server dies is removed by the
  job, and one of a network deleted meanwhile is refused.
- **One lock order** between writers of parts and whoever removes them (written in `S3Vault.Parts`): a lock of
  the network (shared to write a part; exclusive to delete the network), then `vault_uploads`, then, in a
  later statement, `vault_parts`, then `vault_deletions`. The job also removes parts that have no upload,
  which nothing should leave.
- **A part is never held whole.** It is written, already encrypted, to a temporary file (mode 0600, in the
  system temporary directory), sent from that file and removed: on success, on error, and by the process that
  watches its owner when that one dies.
- **A claim per completion.** `knowledge.upload_claims` is taken with one atomic statement, lasts
  `custody_claim_seconds` (60) by the clock of the database, and is renewed every third of it while the file is
  completed. No transaction is open during a call to S3. Before the document is written, inside its
  transaction, the claim is renewed once more: who lost it writes nothing, and removes no part. The rule of one
  document per upload stays as the last barrier. Another server answers `409 completing`. The claim is used with
  `disk` too, where it changes nothing a user sees, and the `TransferGate` still refuses at once on one server.
- **Sweep by upload, not by object.** An upload with nothing written for as long as its link lives, and no live
  claim, loses its parts: one statement, by the clock of the database, at most 100 uploads a pass, skipping rows
  another server holds. Nothing is read from the bucket, so a failing S3 is never taken for an empty one; the
  objects are queued and the job retries until they are gone.
- **Retiring a document** also removes the parts of an unfinished new version of it; deleting a network queues
  every part with its files.

### Consequences

- With `s3` no `TEJENTE_VAULT_DIR` is needed. The temporary directory needs room for the parts being received
  (at most the part size times the concurrent transfers, per server).
- Each part costs one more round trip to the bucket, and a completion reads every part from it.
- Uploads in progress when a server with `s3` is updated past this decision have their parts on its disk, where
  the new release does not look: completing says which parts are missing and they are sent again. What is left
  under `TEJENTE_VAULT_DIR/.stage` is removed by hand. With `disk` nothing changes.
- With `disk`, a server that dies in the middle of a completion leaves its claim: that upload is answered
  `409 completing` until the claim runs out, up to 60 seconds.
- **Old nodes do not know the new tables.** This holds during a rolling update and after going back to the
  previous release. Deleting a network on an old node leaves its rows in `vault_uploads`, `vault_parts` and
  `upload_claims` and the objects of its parts; an upload whose parts reach old and new nodes keeps naming
  missing parts. With `s3`, stop every old node before serving with the new one (no rolling update), and do
  not delete networks on the previous release. If one was deleted there, remove its rows from those three
  tables in the database and, in the bucket, what is under `<prefix>/<network>/`.
- A claim whose database cannot be reached for its whole life may be taken over; the first server then writes
  nothing.
- Several servers still have the limits listed by SPRINT-088 for what each keeps to itself (its sprint file).

## ADR-106: A server is installed with one Docker Compose file and Caddy

- **Date:** 2026-12-22
- **Status:** Accepted
- **Context:** Coolify (ADR-051) is how the hosted deployments run. Somebody with a clean Linux server needs the
  application, its database and HTTPS without it; `docker-compose.yml` is for development (exposed database,
  password `postgres`).

### Decision

- `deploy/` holds `docker-compose.yml`, `Caddyfile` and `.env.example`: the three files a server needs. The
  project is `tejente-prod`, so it does not mix with the development one.
- **Caddy** terminates HTTPS. Its site address and `TEJENTE_PUBLIC_URL` of the application are the same variable,
  so they cannot disagree. It overwrites `X-Forwarded-For` and `X-Forwarded-Proto`, which the application trusts.
- **Required values stop the compose** (`${VAR:?}`); none has a default. The administrator variables stay optional,
  as in the application, so they can be removed after the first start.
- **The application stays at one replica** and migrates when it starts, as in ADR-051.
- `deploy/smoke.sh` is the test of these files, run by the `install-smoke` job of CI under the gate of ADR-100.
  It tries the HTTPS path with a `.localhost` name and the certificate authority of Caddy; a public certificate
  is not tested.

### Consequences

- The image is private until it is published: until then a server needs registry access or a local build.
- CI builds the release image on every pull request that changes `tejente/`.

## ADR-107: A release publishes a tested two-architecture image and the files that install it

- **Date:** 2026-12-22
- **Status:** Accepted
- **Context:** ADR-106 installs a server from three files and an image that only existed for amd64, and a release
  had no files to download.

### Decision

- **Native runners,** `ubuntu-24.04` and `ubuntu-24.04-arm`, one build each. No emulation.
- **Push by digest, tag afterwards.** Each architecture is checked for secrets, installed with the compose and
  upgraded from the previous release; only then `imagetools create` gives both digests the tags of ADR-051. The
  tags and who publishes them do not change.
- **The release files** are `docker-compose.yml`, `Caddyfile`, `env.example` and `SHA256SUMS`. The compose of the
  release defaults `TEJENTE_TAG` to its own version; the one of the repository still requires it (INS2). The
  template has no leading period because GitHub renames such assets.
- **`contents: write` only in the job that attaches the files.** `release-please.yml` has to grant it to the call,
  which is the ceiling of the called jobs.
- **The upgrade test starts from the newest release below the one being built that has `SHA256SUMS`,** uploaded
  last. None is a visible skip; an error asking or downloading is a failure.

### Consequences

- An arm64 runner is needed: it works for this private repository in a free organization (run 51178685261), and
  its minutes are billed while the repository is private.
- A release whose image fails has no tag and no files until the failed jobs are run again.
- The first release with files has no upgrade test, and attaching them is only proven by that release.

## ADR-108: A disk vault is copied to S3, and what counts as shredded is what the records say

- **Status:** Accepted (2026-12-22), by the sprint SPRINT-089. Builds on ADR-102 and ADR-105
- **Context:** A server with its files on disk has to move them to S3 without handling them by hand, keep
  working meanwhile, and in the end remove the local copy. The disk vault removes both files when it shreds: it
  leaves nothing, so a missing file looks the same as a directory that is not mounted. And the S3 vault kept no
  trace of what it had shredded, so a second copy would bring it back.

### Decision

- **Two commands of the release**, run with `eval`: a copy that can be repeated and a removal that needs
  `confirm: true`. One lock of the session in Postgres lets one run at a time.
- **Copy the bytes, verify, then record.** The object is what is on disk and the wrapped key is the same. It is
  announced in `vault_deletions` before it is sent, read back and opened, and recorded under the vault lock a
  retirement takes, so an interruption leaves no record without a verified object and no object for ever.
- **Shredded means what the records say.** Nothing points at the content (the rule of a retirement,
  `CustodyEnd`) and either a retired document had it or S3 shredded it (`vault_shredded`, the ref alone). The
  absence of a file is required too, and is never enough. A mark left behind loses against anything that points
  at the content, so returning to disk and depositing again cannot lose it.
- **`vault_files.origin`** says `disk` for what the copy brought. Any store on S3 clears it, and so does the
  removal before it deletes. Only rows that have it are removed because the disk shredded them.
- **The removal is all or nothing** in what it checks: every file is read back from S3 first, and one that is
  not safe stops it. It deletes by name, in the folders of live networks only, following no link.
- **Then it deletes ref by ref, looking again.** Checking takes long. Under the vault lock of the network,
  which the record and the retirement of a document take, the files must be the ones seen (inode, size, time,
  the record byte by byte) and the reason must still hold: the same object key in S3, or still shredded, or
  still held by nothing. The object is not downloaded again. A deposit on disk writes its files without that
  lock, so record and content are first renamed aside, looked at once more, and deleted only if nothing was
  written under their names; else they are put back. `DiskVault` writes back a content its record has lost.
- **Just written is kept:** a content without its key, a temporary file, or any file of a content that goes as
  shredded, younger than an hour.
- **A removal that stops is recovered.** What is set aside has a name of its own (`.…aside-…`), apart from the
  temporary files of a write. The next copy or removal puts a pair back when the record opens the content and
  the records do not say it was shredded, by a hard link, which never writes over a file; what cannot be put
  back counts as the file it was (verified in S3 before it is deleted, or a block) and is named. S3 forgets that
  a file is the disk's only once it is set aside, and before it is deleted.
- **A directory of another database is refused:** folders of files and none of a known network.
- **Folders of deleted and unknown networks are reported and left**, not copied and not a failure: removing
  them is not part of moving a vault, and with a wrong database every folder is unknown and nothing is touched.
  Parts of unfinished uploads are left too.

Rejected: marker files in the vault directory to recognise it (they write into the disk vault, and a restored
backup carries them anyway); trusting the record of a file as proof that S3 has it; refusing the whole removal
for a folder of a deleted network.

### Consequences

- A file removed from the disk by hand, or lost, stays in S3 and is reported.
- A shred the records cannot show (a content stored with no document whose import produced nothing) may stay
  in S3; the opposite error, removing something held, needs the records to be wrong.
- The copy skips what is recorded without reading it again: an object damaged later is found by the removal,
  which then refuses; `docs/FILE_UPLOADS.md` has the repair.
- A server still on disk cannot be told from the command: the guide says to remove the local copy only once
  every server is on S3.
- What is left of the window with a server on disk. The vault lock does not cover a store: it runs from
  `DiskVault.put` to the commit of the record, and while that is uncommitted nothing says the content is held.
  The record is written under the vault lock only if the content is still on disk, and it is stored again
  otherwise (ADR-111). A file that would go as shredded is kept for an hour after it was written,
  which covers that time; one that goes as stored in S3 does not need it while S3 keeps it, but a retirement on
  another server that is on S3 can then remove it before the import commits. Besides, a store that read the
  record before it was renamed and writes it after the last look leaves a record without content. In those
  cases the only copy of a needed content can be lost, and the file has to be sent again. With every server on
  S3 nothing writes on disk and none of them happens.
- A release from before this one that serves S3 leaves no mark; the retired documents still keep their content
  out of the copy.

## ADR-109: A server is installed by `install.sh` and operated by the `tejente` command

- **Date:** 2026-12-22
- **Status:** Accepted
- **Context:** ADR-106 and ADR-107 give a server three files and an image, but the person still installs Docker,
  invents secrets, writes `.env` (where compose alters `$` and ` #`) and knows which values must never change.

### Decision

- **Two POSIX sh scripts,** `deploy/install.sh` and `deploy/tejente`, assets of each release. sh and not bash:
  `curl ... | sh` runs the installer with `/bin/sh`, and one language serves both.
- **The installer of a release is pinned to it,** so that it and the files it downloads are of one version.
- **Nothing is changed without a yes** on the terminal; `--unattended` is the only other yes. Docker is installed
  only with the commands of its guide for Debian, Ubuntu, Fedora, CentOS and RHEL, shown first. An old Docker is
  not upgraded: other services may depend on it.
- **The minimums of memory, disk and ports are of a new installation.** An existing one took its share of the
  disk and holds the ports, and refusing to run over its memory would not stop it: a second run only restores
  missing files and starts it.
- **`.env` is data, never code.** Values are written in single quotes (only `\'` is an escape there); a value
  compose cannot read back is refused. Secrets move only through builtins of the shell, never as arguments.
- **What may be shown is a list;** any other variable is a secret.
- **The variables the first start fixes cannot be set,** and `tejente install` refuses to generate secrets when data
  volumes exist without their `.env`.
- **With mail, OAuth is on for every network** (`TEJENTE_OAUTH_NETWORKS=*`) unless `.env` already has a line for
  it, even an empty one (a choice of the person): Claude and ChatGPT connect only that way, and its PIN goes by
  e-mail. So the installer writes no line when there is no mail.
- **One writer of `.env` at a time,** by `flock`, or by a directory naming its process and start time.
- **Storage variables are settable with a warning,** not protected: the move of ADR-108 needs them.
- **`tejente admin`** sends the address to the running release encoded in base64, so it is never read as code.
- **Tests:** stand-ins for what the scripts change, the real `docker compose config` for the values, and a real
  unattended install on a privileged container with its own Docker (no access to the socket of the host).

### Consequences

- `SHA256SUMS` proves integrity, not origin: who can replace the release can replace both.
- Updating, rolling back, backup and restore are not in the command yet.
- The one line needs the repository and the image public.

## ADR-110: Updating makes a backup first, and a backup rebuilds an installation

- **Date:** 2026-12-23
- **Status:** Accepted
- **Context:** ADR-109 left updating, rolling back, backup and restore out of the command. The data is in PostgreSQL
  and in the `vault` volume, readable only with the keys of `.env`; the role `tejente_app` is in no dump, and the
  password of the database is fixed when its volume is created.

### Decision

- **A backup is one tar** of `pg_dump -Fc`, the vault, `.env`, a manifest with the version of the running image and
  their checksums. Not encrypted: it holds the keys that would open it, and says so.
- **The application is stopped while it is copied,** also when it is in a crash loop. The vault is written before the row but shredded inside the
  transaction of a retirement, so no order of copying a live system keeps every row with its file.
- **Restore checks the file whole first,** then replaces `.env`, sets the password of `postgres` to the restored one,
  creates the role, loads the dump into a new database in one transaction and fills the vault. It refuses a version
  that would be older than the backup's: migrations only go forward. Versions that are not releases must be equal.
- **Update** verifies the files of the release as the installer does, fetches the image, backs up and only then
  switches. A downgrade and a tag that is not a release are refused. Every new file is written beside its place
  before any is renamed; a failure or signal in between puts the previous ones back.
- **Rollback is one step,** with the files and version that `update` kept, keeping the data, because a release only
  expands the schema: the previous release runs on the schema of the next one, and nothing is promised further. It
  keeps the newer command, which `update` had installed: an older one might not know how to restore. It is refused,
  and a restore on a clean installation of that version is what is left, when the installation is no longer on the
  version the update went to, or when the update skipped releases.
- **Skipped releases are told by the numbers:** only X.Y.Z+1, X.Y+1.0 and X+1.0.0 follow X.Y.Z. A patch of the
  earlier line that was published in between (v1.0.0 to v1.1.0 when v1.0.1 existed) is not seen: telling it
  needs the list of releases, which the command does not ask for.
- **An update is pending until it gets healthy,** at once, by a later `start` or `restart`, or found healthy by the
  next `update`. While it is, another
  update keeps what to go back to, and only records its new target.
- **One command that changes or copies the installation at a time,** `start`, `stop` and `restart` included.
- **Tests:** the docker stand-in of ADR-109 for the refusals and failures, and `deploy/recovery_e2e.sh` for the
  recovery, on a server of its own with the models replaced by a stand-in inside the running application.

### Consequences

- A backup and an update have downtime, which grows with the data.
- A backup needs about twice the size of the data free on the disk.
- With the vault on S3 the bucket is not copied: its backup is the provider's matter.
- An update that skips releases has no rollback: its backup is the way back, and what was written since is lost.
- Scheduled backups, rotation and external destinations are not here.

## ADR-111: A content is recorded only while the vault still has it

- **Status:** Accepted (2026-12-23), by the sprint SPRINT-102. Refines ADR-009 and what ADR-108 says of a store
  that crosses a retirement
- **Context:** A content is stored outside any transaction and recorded afterwards, so a retirement of the
  same content may shred it in between. `ingest` and `propose` stored once and lost it. `deposit` and the
  completion of an upload stored again after committing: when that second store failed, the document was
  already recorded, its answer saved, and its content perhaps gone.

### Decision

- The four write their record under the vault lock, the one a retirement takes to shred, and before its
  first write ask the vault whether the content is there (`exists?`: a query to the database on S3, the local
  folder on disk, so no external call while locks are held).
- When it is not, nothing is recorded, it is stored again outside the transaction and the record is tried once
  more; then `vault_unavailable`. There is no store after the commit (`Shared.Application.VaultStore`).
- A claim proposed with a file takes the vault lock too, and so does an ingest that keeps one.

Rejected: keeping the store after the commit and undoing or marking the record when it fails (the events and
notices of the record are already out, and a repetition with the saved answer stores nothing); storing inside
the lock (an external call while locks are held).

### Consequences

- A failure leaves no record, so repeating the call, with the same `requestId`, is the whole recovery.
- A vault says it cannot give bytes with `VaultReadError` (domain), disk and S3 alike, so a use case never takes
  another error for it. The disk vault answers `{:error, reason}` to what it cannot write, as S3 does.
- It rests on every shred of a content taking the vault lock. The purge of a deleted network does not, and
  stays as it was. Instead, each write looks at the status of the network after storing and removes the files
  of a deleted one (TN12, SPRINT-112): the delete records `deleted` before it purges, so one of the two removes
  them.
- The writes that keep a file are serialized per network with each other and with retirements for the time of
  their transaction, as deposits already were.
- What S3 holds is taken from its row in the database: an object lost in the bucket with its row still there
  is not noticed here.

## ADR-112: One server delivers each webhook subscription, under a lease in PostgreSQL

- **Date:** 2026-12-23
- **Status:** Accepted by the sprint SPRINT-103; the design is reviewed by a person in its pull request
- **Context:** Every server started the delivery of every stored subscription (MC7), so each event was posted
  once per server, and `events/unsubscribe` or a new secret given on one server did not reach the process of
  another, which wrote the old row back with its next cursor. `phantom_mcp` (then ref `1de2b8c`; 0.10.0-rc.1 since
  ADR-123, which finds it the same way) finds the process of a subscription with `Group`, which only sees connected nodes; ours are not connected. Connecting them is
  not enough: a delivery that finds its key taken on another node deletes the row, because the library expects
  one store per node.

### Decision

PostgreSQL says which server delivers each subscription. All of it is our store, our router and one process
of ours; the library is not changed.

- **Lease.** `knowledge.event_subscriptions` gets `owner` (a random id of each boot), `generation` (grows each
  time somebody takes the row) and `lease_until`, all nullable. The times are those of the database.
- **One process per server** (`TejenteWeb.Mcp.Deliveries`) replaces the unconditional restore. It does two
  things apart, so that one never waits for the other.
  - **The round**, every 10 s, only talks to the database: it renews its rows (one `UPDATE` per network, under
    RLS) and reports that at once, which moves the deadline; then it claims the rows with no owner or an
    expired lease (one conditional `UPDATE` per network, so of two servers one gets each row) and removes
    expired subscriptions and those to event types that are gone. The local deliveries whose row it no longer
    holds are stopped.
  - **The starts** of the rows it holds and does not deliver wait in a queue and run at most 4 at a time, each
    in a process of its own that reads the subscription and its network before handing them to the
    supervisor of the library, which starts one child at a time and so must not wait for the database.
    After starting, it looks again: if the row is no longer the server's, the delivery is stopped. One that
    takes more than 15 s is killed. Those processes end with the coordinator; a new coordinator finds the
    deliveries that are there and queues the rest.
- **A start that fails** (the database, a member removed, a network suspended, a process that dies) releases the
  row, so another server may try; this one claims it again after 1, 2, 4 ... 32 rounds. A row is held only while
  it is delivered or waiting for its turn. A subscribe answered as done ends that wait. The release names each
  row by id and generation, and leaves out a row with a request under way or a delivery, so a round never
  releases one subscribed after it read it (SPRINT-112). The orderly stop releases every row of the server.
- **An expired subscription is never started:** it is left out of the queue, the start checks again when it
  reads the row, and a round removes it, only if it is still expired.
- **Guarded writes.** A delivery only updates or deletes the row while `owner` and `generation` are those it
  started with; it never inserts. Only a real `events/subscribe` inserts, and on a row that is already there
  it keeps the saved cursor.
- **Ownership before posting.** When a delivery reads events, the server asks the database whether it still
  holds the row before handing them to the library. If not, or if the database does not answer, the read
  gives nothing and the cursor stays. A read that finds nothing asks nothing more.
- **Subscribe or refresh on a server that does not deliver.** Before the library handles the request, the
  router takes the row (whoever holds it) and starts its delivery here with the saved cursor and the old
  secret. The library then finds a local process and refreshes it as on one server: new secret and expiry,
  five minutes of grace for the old secret, no new challenge, and the saved cursor in the answer. The answer is
  given only when the row holds the secret and the expiry asked for; otherwise it is done again (twice at
  most) and then refused with an error the client may retry. The row moves before the library checks the secret
  and `ttlMs` (only its private functions know the rules): a request refused for those moves the subscription
  to this server and changes nothing else. A request for an unknown event, wrong arguments or a claim the
  caller cannot see moves nothing.
- **Unsubscribe on any server** deletes the row (of that principal and network). The owner reads nothing from
  then on and stops the delivery in its next round.
- **Orderly stop.** All deliveries hand off at the same time, within 7 s in all; those that have not finished
  are stopped, and the rows are released, inside the 10 s the supervisor gives.

### Numbers

| | |
|---|---|
| Lease | 30 s |
| Renewal and claim round | 10 s |
| A server that has not renewed stops all its deliveries | 25 s after the start of its last renewal (5 s before the lease ends), however long the starts take |
| Takeover after a death | the rows are claimed within 40 s (lease and one round), then started in turn |
| Takeover after an orderly stop | claimed within 10 s; the stop takes at most 7 s: posts in flight finish and save the cursor |
| Starts | 4 at a time, 15 s at most each |
| Change or unsubscribe made on another server | no new event is posted from then on; the old process ends within 10 s |

The times are in `config :tejente_web, TejenteWeb.Mcp.Deliveries` (`lease_ms`, `renew_ms`, `stop_ms`,
`start_concurrency`, `start_timeout_ms`, `hand_off_ms`); keep `renew_ms` < `stop_ms` < `lease_ms`. The last one
of many rows starts after about rows x time of one start / 4: 500 rows at 50 ms each, some 6 s.

The 40 s are the sum of two things the tests check apart: a lease never ends later than `lease_ms` after its
renewal, by the clock of the database, and a row whose lease ended is claimed in the next round. The seconds
measured on a machine depend on it, so no test asserts them.

**Repeated events** (same `eventId`): delivery is at least once, and nothing is lost, because a takeover
starts from the saved cursor, which only passes an event once it and all before it were answered or given up.
After a death or a takeover, what is after the cursor is posted again: with an endpoint that answers, the
posts in flight; with one that fails, everything published since the first unanswered event. After an orderly
stop, nothing is repeated unless a post took more than the time of the hand off.

Events a server had already read may still be retried by it for up to 10 s after an unsubscribe or a new
secret made elsewhere (25 s when it has lost the database).

**A refresh on a server that does not deliver moves the subscription there.** Posts in flight are repeated, the
count of failures towards suspension starts again, and a second move within 5 minutes of a change of secret
loses the grace of the old one.

**Idle cost per server:** 6 rounds a minute, each one `SELECT` plus one `UPDATE` per network it holds rows in
(each in its own short transaction); one claim `UPDATE` per network with rows to take. A start reads the row,
its lease and the configuration of the network, and looks at the lease once more. No query per delivery
while there are no events, and one primary key `SELECT` per read that finds some (ADR-124 adds the check of the
key before every read). A row that cannot start
costs one claim, one attempt and one release each time it is tried.

**Pool** (ADR-075): the round uses one connection of the knowledge pool and each start under way one at a time,
so at most 5 of its share (15 of the default budget of 30), and at most 4 of the networks pool while the
configurations are read. A pool smaller than that only makes them wait. No external call inside a
transaction.

### During a rolling update

The migration only adds nullable columns, and the previous release keeps working on them: it names its columns,
and its writes leave the new ones as they are. While both run, the old server delivers every subscription it
restored, so events may be posted twice, as before. Its cursor writes and its `events/subscribe` do not move the
lease: a secret or expiry changed there may be written over by the new owner, or go unnoticed by it, until the
client refreshes on a new server. An unsubscribe made on a new server may be undone by an old one saving its
cursor, which inserts the row again. **That row stays after the update ends**, is taken by a new server and is
delivered, for ever when it has no expiry: whoever unsubscribed during the update must unsubscribe again once it
has ended. The rest ends when the last old server stops.

### Rejected

- Connecting the nodes: the library deletes the row of a delivery taken elsewhere, and it needs distribution
  between servers that today share only the database.
- A lease checked only by the periodic round: a change made elsewhere would be ignored for up to 10 s.
- Starting inside the round (the first version of this decision): with enough rows a round outlasted the
  deadline, which stopped everything it had started, every time.
- Keeping the row of a delivery that cannot start: a failure of this server alone would keep the others away.
- Telling the owner with `LISTEN/NOTIFY`: a second channel to keep alive for what the check before posting
  and the next round already do.
- Stopping a delivery by raising in the store: several restarts in a row would end every delivery.

### Consequences

- The server that runs first takes every free subscription: they are not spread between servers.
- A member removed or a network suspended or reactivated: the subscription starts again by itself from the saved
  cursor, within 32 rounds, and posts the events of the time without access, filtered by the permissions of
  now.
- A subscription suspended for failures starts active on the server that takes it over, and the grace of an
  old secret does not survive a takeover (nor did it a restart).
- After a crash, a single server waits for its own old lease (at most 40 s) before delivering again; a refresh
  of the client brings it at once.
- The router depends on how the library derives the id of a subscription, and the process on the names of its
  delivery processes; both are checked by the tests with two servers when `phantom_mcp` is updated.

## ADR-113: The instance account names only the first administrator of a network

- **Date:** 2026-12-23
- **Status:** Accepted (SPRINT-105; amends ADR-032)
- **Context:** ADR-032 kept the instance account out of the networks and SPRINT-100 made it impossible for one
  account to be both. It still reached a network by other doors: it reset any member's password and received the new
  one, created accounts with a password it saw, added members and administrators to any network and was always shown
  invitation links.

### Decision

- Of the people of a network, whoever is not its admin by membership may only invite the first administrator
  (permission `networks.membership.invite_first_admin`, which replaces `networks.membership.add`). The limit is in
  the use cases, not in the role: the platform role `admin` holds every permission and is limited the same way.
- "First" is asked inside the transaction under an advisory lock of the network, reading invitations before
  memberships, so two at once make one and an acceptance in between is seen as one or the other.
- `accounts.user.reset_password_any` is removed. A lost password is recovered by mail; a custom key that still
  carries the old name grants nothing, and an unknown permission does not stop the start.
- With mail configured the instance never sees an invitation link, also when sending fails.
- The screens of the instance about members, new accounts and resets are removed.

### Consequences

- The instance starts without mail, but then whoever sees the link of the first administrator could join with it.
- A person in two networks, or an administrator who lost their password, recovers it only by mail; without mail,
  it has to be configured first.
- A network whose only administrator also loses their mailbox is not recovered from the app: two administrators
  are recommended.
- Whoever controls the server or the database can always do more than the app.
- Existing members, administrators and open invitations are not changed. No migration.

## ADR-114: The onboarding confirms the administrator's e-mail and sends a test mail

- **Date:** 2026-12-23
- **Status:** Accepted (SPRINT-106)
- **Context:** passwords of a network's people are recovered by mail (ADR-113). "Me, with another account" created
  the account at once, so a mistyped e-mail, or mail that did not work, went unnoticed until the password was lost.
  The system check only read whether mail was configured.

### Decision

- With mail configured, "Me" confirms the e-mail with a six-digit code before anything is created. The e-mail is
  asked alone first, so no password is kept between requests. The server decides from its configuration whether a
  code is needed. Without mail "Me" works as before and says the e-mail is not confirmed.
- The codes have their own table (`accounts.email_codes`): `login_codes` needs an account to be verified, and a code
  asked for one thing must not serve for the other. Same duration, attempts and limits as the sign-in code. The
  limits count the codes made; a refused request is told so, since whoever asks is the instance account.
- The system check sends a real mail to the account that runs it, once per start of the server while it goes well.
  A failure warns and does not block, as missing mail.

### Consequences

- With mail configured but failing, "Me" cannot go on until the mail is corrected or its configuration removed and
  the server restarted; nothing is lost (ON13).
- Accepted by the provider is not received: no text promises it arrived.
- One new table, expand only; going back leaves it unused.

## ADR-115: The instance sends its mail over SMTP, besides Resend, always encrypted

- **Date:** 2026-12-23
- **Status:** Accepted (SPRINT-107)
- **Context:** an installation could only send mail through Resend. Whoever installs Tejente may have, and be bound
  to, their own mail server.

### Decision

- A second adapter, `TejenteWeb.Mail.Smtp`, configured on the server as Resend is. It takes all its settings from
  the configuration it receives, so that a network's own mail can use it later (SPRINT-109).
- The connection is always encrypted and the certificate verified. There is no setting to turn either off.
- Library: `mua` 0.2.6 (MIT, no processes, verifies certificates by default), used through its low-level commands:
  its `easy_send` uses STARTTLS only when offered and would send the password in clear. It does not build the
  message, so `Mail.Smtp.Message` does (base64 parts, RFC 2047 words for what is not short ASCII).
- One provider only: any `TEJENTE_SMTP_*` variable chooses SMTP, and then `TEJENTE_SMTP_HOST` is required. With
  `RESEND_API_KEY` as well, the release does not start. A half-written configuration stops the start instead of
  leaving the instance silently without mail.
- One attempt, 15 seconds in all, in a process of its own that is killed at the limit. No queue, no retries.
- The log says which of six reasons failed, and nothing the server said; `:ssl`'s own alerts are silenced for this
  connection.

### Consequences

- Turning SMTP off means clearing every `TEJENTE_SMTP_*` variable that is set, not only the server; the page of the
  e-mail code and the `tejente` command say which.
- Addresses with characters outside ASCII are refused (they need SMTPUTF8).
- A server without encryption or with a certificate signed by itself cannot be used; neither can one that only takes
  OAuth.
- Accepted by the server is not received.

## ADR-116: The instance account has a grid menu, and sees its mail without being able to change it

**Status:** accepted, SPRINT-108.

**Context.** The instance account landed on the list of networks and had no way to know whether its mail worked.
Whoever can change the mail of the instance could point it to a server of their own, ask for the recovery of a
network administrator's password, read the link and enter the network, which ADR-113 closes.

**Decision.** `/admin` is a grid menu of the platform accounts, each tile under its own permission, and is where
the instance account lands. `/admin/settings/email` shows the mail, tests it and gives the commands of the
server; it changes nothing. A new permission, `ops.mail.read`, goes to `instance_admin` (and so to `admin`); as
every `ops.*`, no full API key carries it. A test goes only to the address of the account, at most 5 per account
and hour, counted in memory: a restart forgets, and each server counts its own.

**Consequences.** The mail is still changed with `tejente config set`. The reason of a failed delivery reaches the
screen as one of the closed list of ML3, never the text of the provider.

## ADR-117: The menu of the instance says its state and what needs attention, and runs the system check again

**Status:** accepted, SPRINT-111.

**Context.** The menu of ADR-116 led to the sections but said nothing of them, and the system check existed only
during the onboarding.

**Decision.** `/admin` reads, when it opens, one aggregate per source: the networks with their status and whether
some member is their administrator (`SummarizeNetworks`, `networks.network.list`, two queries in all), the AI
cost report with the states it already computes, the dead deliveries of each outbox and whether mail is
configured. Each only under the permission of its tile. `/admin/system` shows the check of the onboarding, for
who may create networks. Its last result is kept in memory per sign-in, for the tile; the menu never runs it.

**Consequences.** No migration. The read across networks names no person and reads no content. A restart, or
another sign-in, shows «Run the check» again; with several servers each keeps its own. A test mail is part of the
check, as in the onboarding (ON39: one per start while it goes well).

## ADR-118: A network may send its messages through its own mail

**Status:** accepted, SPRINT-109.

**Context.** One configuration sent the mail of every network. A network wants its messages to come from its own
sender, and whoever writes a server name on a web page must not reach the network of whoever hosts Tejente, nor
get a stored password sent elsewhere.

**Decision.** `networks` keeps at most one mail per network, its secret encrypted with AES-256-GCM (key derived
from `SECRET_KEY_BASE`, the network as additional data) behind a port, apart from the encryption of `knowledge`,
which `networks` cannot depend on. Only an administrator by membership changes it, on the web: an agent key is
refused, so the key never goes through the chat of an agent. It is saved only after a test with exactly what is
stored, and the stored secret is kept only while provider, server, port and user stay. The web refuses ports other
than 465, 587 and 2525 and servers that are not on the public internet, resolves the name once and connects to the
checked address verifying the certificate for the name (`TEJENTE_MAIL_ALLOW_PRIVATE` lifts it). A message of a
network goes by its mail, else once by the one of the instance, and the failure is shown to the administrator. The
instance account does not see whether a network has its own.

**Consequences.** One new table; going back leaves it unused. Changing `SECRET_KEY_BASE` makes the stored secrets
unreadable: they are asked again. Whoever runs the mail server of a network reads what goes through it, links of
invitations included. A server that accepts a message and then cuts the connection may give a repeated mail when
the other way is tried. With several servers each counts its own tests. Only one of the checked addresses is used
(an IPv4 one when there is): if it does not answer, the others of the name are not tried. What a server may send is
bounded: a line by its size, and all of it by the memory of the process that talks to it.

**Amended by SPRINT-110.** An account is one for all its networks, and whoever runs the mail server of a network
reads what goes through it. So what lets a person in (recovery link, sign-in code, PIN to connect an agent,
password notice) goes by the mail of a network only when the person belongs to no other network, suspended ones
counted, and is no platform account; anybody else only by the mail of the instance, also when it is missing or
fails. One module of the web decides (`Mail.AccountMail`), when the message is sent and outside the request.
Recovery and code exist while the instance or an active network has mail, and their answer never tells whether an
account exists, which networks it has or which mail was used. A documented limit: whoever runs the mail server of
a network can enter the accounts that belong only to it. The mail of a suspended network carries none of these
messages. A link already delivered stays valid for its hour even if the person joins a second network afterwards.
A send under way when the server stops has 40 seconds (one send and its fallback), so the shipped compose gives
the application `stop_grace_period: 45s`; Docker would kill it after 10.

## ADR-119: A deleted network accepts no write, and its delete waits for those under way

- **Date:** 2026-12-24
- **Status:** Accepted by the sprint SPRINT-113
- **Context:** A write looked at the status of its network once, at its start. When the delete arrived after
  that, the write answered `published` or `queued` and its rows stayed in the database of a network that no
  longer existed (reproduced for `propose`, `ingest` and a saved rejection). TN12 had closed it for the files.

### Decision

- **One lock per network**, `pg_advisory_xact_lock` on `network:<id>`. Every unit of work takes it shared when it
  begins, before any other lock, so writers do not wait for each other; then, **in a later statement**, it
  reads the status and fails with `not_found` when it is `deleted`. One statement would not do: it keeps the
  picture it started with and would miss the delete it waited for.
- **An insert outside a unit of work** does the same in its own transaction. Updates and deletes do not need it:
  one that crosses the purge waits for the row, or finds none.
- **Recording `deleted`** takes the lock exclusive in a transaction of its own, which ends before the purge.
  From then on no write is open and none begins, so the purge needs no lock. Whoever takes it exclusive holds no other lock.
  `RecordNetworkStatus` never takes a network out of `deleted` (TN5).
- **What removes** goes through `EctoUnitOfWork.whatever_status/3`: the purge of the rows, and of the files and
  parts on S3 (ADR-105). So does the copy of a disk vault, which looks at the status itself under the lock of
  the parts. Who writes a part of an upload is refused like any other write, as an upload that is over.
- **Consumers** (`MemberRemoved`, `AreasChanged`) take a deleted network as done. One that crosses the delete
  fails once, and its redelivery finds the status.
- **What older writes left** is removed at the start of the server, for the networks whose status is `deleted`
  here and in the `networks` context, and only when something is left. Doing it at every start also covers a rolling deploy, where the release
  before this one does not take the lock.

### Alternatives

- Removing the rows from time to time: they stay until then, and the false `published` remains.
- Looking at the status again without a lock: it misses a transaction that is open.
- `FOR SHARE` on the row of the status: a network with no row would not be protected, and every write would
  write that row's header.

### Consequences

- No statement more per unit of work: the lock goes with the one that sets the network, and the status with the
  one that asks for the keys of the areas. An empty one took 2.35 ms before and 2.39 after.
- The delete waits for the longest transaction open in the network, and new writes of it wait meanwhile. No
  external call runs inside a unit of work, so it is short.
- A read that saves something (the usage of a search) answers `not_found` when the network is deleted meanwhile.

## ADR-120: A network may pay its AI with its own OpenRouter key, and the instance may demand it

- **Date:** 2026-12-24
- **Status:** Accepted, SPRINT-114 and SPRINT-115
- **Context:** One key paid the AI of every network. A network wants to manage its own spend, and whoever runs an
  instance wants some networks to bring their own key.

### Decision

- **`networks` keeps the key**, as it does with the mail of a network (ADR-118): encrypted with a key derived from
  `SECRET_KEY_BASE`, changed only on the web by an administrator by membership, and saved only after a test with the
  configured models. `knowledge` gets it through a function of its configuration, once per call.
- **No fallback to the key of the instance**, unlike the mail: the instance would pay without knowing. The call
  fails, whoever made it reads why, and the administrators see a notice until a call works.
- **The instance may demand it.** The demand is a column of the network, not of the key, so it exists before there
  is one. Demanded and missing, the calls stop before leaving: nothing is sent, paid or metered. Everything that
  needs no AI keeps working.
- **What marks a key as failing** is a 401, 402 or 403, or not being able to read it. OpenRouter also answers 403 to
  a text it moderates, with `error.metadata.reasons`: that is not the key.
- **Each call records who paid it** (`key_source`). The budget (ADR-048) warns only about what the instance pays,
  and the total of the instance leaves out what the networks pay, shown next to it. The instance sees that spend,
  never the key, its last characters or its failures.

### Alternatives

- Falling back and warning: the warning arrives after the spend.
- Keeping the key in `knowledge`: the settings of a network and who administers it are in `networks`.
- Suspending a network with no key: it would also stop reading and writing what needs no AI.

### Consequences

- With the key failing, searching stops in that network until it is fixed or removed.
- One more read of the database per AI call, outside the transactions of the use cases.
- Changing `SECRET_KEY_BASE` makes the stored keys unreadable: they are asked again.
- The migrations only add. Going back to the version before this one makes **every network use the key of the
  instance again**, also those that must bring their own, and its calls are recorded as paid by the instance.

## ADR-121: An instance may open registration, and each stranger gets a network of their own

- **Date:** 2026-12-24
- **Status:** Accepted, SPRINT-116 to SPRINT-118 (amends AUTH11, TN6 and ADR-032)
- **Context:** Trying Tejente needed somebody of an instance to create a network and invite. A public demo needs a
  stranger to do it alone, without costing the instance its AI nor its good name as a sender of mail.

### Decision

- **Closed by default, opened by the instance account**, and only with mail and legal texts. Both are asked again
  each time, so losing one closes it without anybody doing anything.
- **A use case of its own**, `OpenNetwork`, not `CreateNetwork` with fewer checks: being open is what allows it, not
  a permission, so nobody gains `networks.network.create`. The birth of a network is shared code.
- **The key goes first and is tested outside the transaction**; the rest is stored at once, under the lock of the
  account (AUTH21) and then one for the whole registration, which is also taken to change it. That order makes the
  maximum and the one per person hold with requests at once.
- **The network keeps where it came from.** Every limit of this kind applies only to `open`, so the networks of the
  instance are never touched by them.
- **The invitations of a day are counted in the admin log**, which already has them, under the lock of the network.
  They count also with a mail of its own, since a failure of that one sends by the instance's.
- **Nothing says whether an e-mail has an account**: the page, the status and the refusals are the same, the mail
  tells its owner, and it leaves in a task so that the time of the answer is the same too.
- **The legal texts are files** beside the compose file: they belong to whoever runs the instance and an update
  must not touch them. *(Replaced by ADR-122.)*
- **Files are counted in a ledger of `knowledge`** (SPRINT-117), above the vault and not in it: the disk has no record
  of sizes, and one count for both vaults cannot differ. The bytes are noted in a short transaction under a lock of
  the network *before* the file is written, outside any call to the vault, so two at once see each other; a write
  that fails takes its note back, and one left by a server that died is settled by the next file after an hour.
  Only networks with a limit have notes, and they have had it since they were born, so nothing is ever recounted.
- **The refusal says the limit, not what is used** (SPRINT-117): that number, asked again and again, would tell a
  member the size of files they cannot see (ADR-071). The administrators have it in the settings.
- **The end of a network is a date of its own, not a sum** (SPRINT-118): what a person was told when they signed up
  does not change with the setting. It lives in its own table, so a network with none has no row and no process
  can delete it.
- **Nothing is deleted without having said it.** The rule is in the aggregate: the date is only the earliest day, and
  what allows the deletion is a last notice that went out a day ago. With the mail broken nothing is deleted. The
  notice is sent outside any transaction and noted after it, only for the date it told.
- **The account goes by an event**, not by a call: `networks` says that a network ended and who had created it, and
  `accounts` decides under the lock of the account (AUTH21) whether something else needs it. The outbox tries again.
- **`networks` runs its own ticker**, as for the roles that end (SPRINT-030); both share the sweep that one server
  does at a time (`LockedSweep`).

### Alternatives

- A shared network to try: strangers would read each other.
- The instance paying the AI of whoever tries: its cost has no limit. *(Replaced by ADR-128, SPRINT-132: it may pay
  a fixed credit per network under a monthly cap.)*
- A CAPTCHA: a third party in the sign-in page, for what the code, the key and the maximum already stop.
- Creating the network before the key: networks that never work would fill the maximum.

### Consequences

- A person with several e-mails gets several networks; the maximum of the instance is what stops it.
- The address of a deleted network stays reserved, so strangers use up names.
- The previous version ignores the table and the columns: registration is closed and the networks stay. A file it
  stores in a network with a limit is not counted.
- An account keeps its data in the backups until they rotate, and so does a network. The README says it.
- A server that dies between sending a notice and noting it sends that one again.
- The other people of a network that ends keep their accounts, with no network.
- The parts of an upload that is abandoned, also when its document is retired, keep their room until its link ends.
- A member can still tell that something fills the network, because a file that should fit is refused.

## ADR-122: The legal texts are published on the web and every version is kept

- **Date:** 2026-12-25
- **Status:** Accepted, SPRINT-120 (amends ADR-121); completed by SPRINT-121
- **Context:** A new instance had no terms nor privacy policy until somebody wrote two files on the server, and no
  trace of what they said before.

### Decision

- **Two layers**: the licence of the author (`LICENSE`) and the conditions of each instance, which are its own.
- **In `accounts`**, a module of its own: they are what a person accepts to have an account.
- **One publication is everything**: operator, both texts in both languages and one number. They are only added.
- **The number is the key of the table**, so two publications from the same one cannot both be written, with no lock.
- **A default text ships with the release**, in English. It promises things in the name of whoever runs the server,
  so it is shown saying so and does not open registration: somebody has to publish.
- **`{{operator}}` and `{{contact}}` are replaced after the Markdown is read**, so neither can add markup or a link.
- **No files, no draft, no API.** `TEJENTE_LEGAL_DIR` and its volume are removed; no release had them.
- **An acceptance is a row, only added** (SPRINT-121): number, hash, language and date, deleted with the account.
  The hash says which default text it was, which has no number. One per publication; the first date stays.
- **The account and its acceptance are one transaction**: `Users` asks through a port that `LegalTexts` implements.
- **What is accepted is what was shown**: a form carries the number, the language and the hash, the notice the number
  and the language. The server works the texts out again and stores only its own values, if they are the same.
- **A notice, not a wall**: who has not accepted goes on working. Every publication asks again, a correction included.
- **The instance sees totals only**, never who.

### Alternatives

- Keeping the files as an override: two places to look at, and no history.
- Events in the outbox: the table of publications already is the record.
- Blocking until accepted, a grace period, telling it by e-mail, or marking a change as minor: not now.

### Consequences

- The texts are in the database, so the backup has them.
- A server deployed from `dev` with files has to publish them on the web; until then registration behaves as closed.
- The default text is not legal advice.
- One more read for each page of a signed-in person: the number to accept, never the texts.
- The previous version ignores the new table; accounts it creates get the notice later.

## ADR-123: `phantom_mcp` 0.10.0-rc.1 from Hex, and `GET` on the MCP stays 405

- **Date:** 2026-12-25
- **Status:** Accepted (SPRINT-122)
- **Context:** The server ran `phantom_mcp` from a git commit (ref `1de2b8c`), the only git dependency, because
  the Events extension was not in 0.9.0. The extension is now published (SEP-3415) and 0.10.0-rc.1 is on Hex
  with it.

### Decision

- **The version from Hex, exact** (`== 0.10.0-rc.1`), with no fork. A release candidate, because no final 0.10
  has Events, and exact, because a release candidate may break its API. Moving to another version is a change
  somebody makes, with the tests of two servers (ADR-112) and of the split validation (ADR-049).
- **`GET` stays 405** (AUTH8, MC32). This version opens an SSE stream on every `GET`, where it used to answer 405
  without a `pubsub`, and the router cannot turn that off. We send nothing on such a stream and it would hold a
  connection per client, so `TejenteWeb.McpPlug` answers it, after the host and origin checks and
  `TejenteWeb.Mcp.Router.connect/2`.

### Consequences

- The release image is built without `git`.
- What else the version changes is left as it comes: a legacy batch from `2025-06-18` or `2025-11-25` gets 400,
  `events` announces `listChanged: true` (our event types do not change at run time) and `subscriptions/listen`
  works without a `pubsub`.
- With `hasMore` true the library reads the next page at once. A stream does so (MC34). A webhook delivery is
  never told that more wait (`TejenteWeb.Mcp.Events`): the library does not wait for the posts under way nor
  bound them, so a backlog would be posted all at once. It reads one page at each read interval, as before.
- The library still differs from the extension in two places, listed with the comparison in SPRINT-122:
  `events/unsubscribe` of an unknown subscription answers an empty result, and `maxAgeMs` on `events/subscribe`
  does not keep older events from being posted.

## ADR-124: A webhook ends with the key that subscribed it, checked before each read

- **Date:** 2026-12-25
- **Status:** Accepted by the sprint SPRINT-123; it touches security and ADR-112, so a person reviews it in its
  pull request
- **Context:** A webhook subscription kept its network and member, not the key that made it, and a delivery
  rebuilds its session without an actor. After a key was revoked its webhooks went on while the person was a
  member who saw the area: up to 7 days without a refresh, or for ever with no expiry. What goes out is the type,
  the area, the id and a summary of both, never content. The Events extension (SEP-3415) asks to check again
  and to end with `terminated`.

### Decision

- **The row says which key.** `knowledge.event_subscriptions` gets `key_id` (of the API key or OAuth
  connection) and `user_id`, both nullable. Ids only: no token, secret or hash. `events/subscribe` writes them,
  also on a refresh: the last key that subscribed or refreshed is the one that counts. A delivery never writes
  them.
- **Checked when delivering, not when revoking**, so the contexts stay apart and expiry and permissions are
  covered too. Before each read a delivery reads the ids of its row, so a refresh made on any server counts at
  once, and asks `TejenteWeb.Listen.standing_key/3` for the key as it is now. A key that no longer stands, or
  without the permission of the event, ends the subscription: the row goes and one signed `terminated` is posted.
- **Only a clear answer ends it.** A database that does not answer, a timeout or an exception reads nothing and
  keeps the cursor and the row (as MC29). Posts of events read before go on being retried.
- **A refresh is not lost to the end of the old key.** The router writes the new key on the row *before* the
  library applies the refresh, and puts the old one back if the library refuses it. The delivery removes the row
  in one statement, only while it holds it and only if nothing has written it since the key was read (its
  `xmin`); only then does it answer the library with a refusal, which posts `terminated`. Otherwise it reads
  nothing and judges again at the next poll. What the library deletes after that is ignored, as a subscription
  made again has the same id.
- **An OAuth connection stands while it is not revoked and its client has a live token** of that person for that
  network: an access token or a refresh token (30 days) neither revoked nor expired. The
  connection has no expiry of its own, so this is how it expires, and how a token the agent hands back ends
  its webhooks. A new consent of the same client adds a connection and does not revoke the one before, which
  `Listen.key/3` then refuses for its listen token: a webhook goes on, with what that client may do now.
  Boruta writes the new token of a refresh before it revokes the old refresh token, so a rotation leaves no gap.
  The check does not mark the connection as used.
- **With OAuth off for the network** (`Pilot.enabled?/1`, which refuses its tokens) the webhooks of its
  connections are read nothing and keep their row and cursor, and go on when it is on again if a token is still
  live by then: the agent is cut off, and it is a setting of the instance that can be turned back. A connection
  revoked meanwhile is ended.
  API keys are not affected.
- **Old rows** have no key and are delivered as before until their client refreshes them: nothing says which key
  made them.

### Consequences

- Each poll of a webhook (5 s) now costs a read of its row and of the key and its owner (an OAuth connection:
  a few more), also while there are no events.
- Two agents of one person that ask for the same address, event and arguments share one subscription, as the
  library derives its id from the person: it follows the last that refreshed.
- Posts of events read before the revocation may still be retried until the next read ends the subscription.
- A subscription suspended for failures reads nothing, so its row stays until a refresh (which brings its own
  key), its expiry or a takeover; nothing is posted meanwhile.
- A refresh that reaches the server after the old key was already judged and removed is answered with an error
  the client may retry, or makes the subscription anew from now.
- A refused refresh puts the previous key back only if nothing has written the row since. When something else
  did (another refresh, a renewal of the lease), the row keeps the key of the refused request, which had passed
  authorization; two refused refreshes at once may leave the key of the first. Neither keeps a webhook alive
  for a key that no longer stands.
- `/oauth/revoke` answers `unsupported_grant_type` to the clients registered today, which are not given the
  `revoke` grant: until that changes an agent cannot hand back its token, and the person revokes it.
  *(SPRINT-127, OA10: they are given it now.)*
- **During a rolling update** an old server that refreshes a row does not write the key: the row keeps the one
  it had until the next refresh on a new server. An old server delivering a row does not check it.
- Streams open when the key is revoked are not ended (they keep the actor of their request) and go on sending
  until they close. That is left for a change of its own. *(SPRINT-128, ADR-126: they are ended now.)*
- To go back, revert the code; the columns may stay.

## ADR-125: People follow a workflow by e-mail, from a queue written with the event

- **Date:** 2026-12-26
- **Status:** Accepted by the sprint SPRINT-125; it sends data by e-mail, so a person reviews it in its pull request
- **Context:** `subscribe` follows knowledge and the MCP event `knowledge.workflow` (SPRINT-124) is for agents. A
  person who wants to know how a case goes had to ask an agent.

### Decision

- **A subscription of its own** (`knowledge.workflow_follows`): one by person and workflow, events with optional
  phases, no end date. It needs `knowledge.workflow.read`, `knowledge.work.read` and `knowledge.claim.subscribe`;
  no new permission.
- **A queue written in the transaction of the event** (`knowledge.workflow_mail`), with the values of that moment,
  unique by subscription and event. Nothing is sent there. The write runs in a savepoint: an error loses that mail
  and is logged by its kind and the ids of the event and the network, and the case still moves. With no
  subscription in the area that is three statements by case, work and workflow event (`SAVEPOINT`, the read,
  `RELEASE`): the read needs the savepoint too, as a failed statement would otherwise end the transaction.
- **A scheduler process sends**, outside any transaction: it reads the network configuration again, checks
  membership and access of each person, groups what waits into one mail, marks each on its own, retries and drops
  after 48 hours. Sent rows are kept 48 hours, which is what keeps an event from being queued twice.
- **What the mail says is an exception to ADR-026**, which keeps content out of notifications: names of the
  workflow and the case, titles of works, who has it, who did it and the reason go in the e-mail of a person who
  asked and who sees the area. Descriptions of works and the content of claims and documents never do.
- **A person's own changes are told too**, since an agent acting with their key is how most changes are made.
- **Losing access ends the subscription for good**: getting it back does not bring it back.
- **Seeing the area is not seeing the workflow** (WF5): one that never had an approved version is told, listed
  and named only to who may see it now. The subscription is kept, as the version may be approved later.

### Consequences

- Mail that left cannot be called back: a person who later loses access keeps what they received.
- With several servers the scheduler runs on one at a time (advisory lock); a server that dies between sending and
  marking sends that mail again.
- A subscription to a workflow whose first version is rejected stays until the person ends it or loses access.
- A workflow has no web page, so only what is of a case carries a link.
- To go back, revert the code; the tables may stay.

### Amendment (SPRINT-126): own templates, hourly limit, summary and leaving from the mail

- **Templates live in the subscription**, as two optional keys of an entry of `events`, and are read when
  sending. An earlier release reads such a subscription and ignores them. Fields are checked against the same
  closed table that names the events.
- **The limit counts mails that went out**, in `knowledge.workflow_mail_log` (one row by mail, kept 48 hours),
  not the rows of the queue: they go away with a subscription. Above 30 an hour one grouped mail is sent and
  then the rest waits; that mail takes at most 100 events, as any grouped one, and says so.
- **What waits goes out least recently tried first**: never tried, then by last try, then by age. Who waits for
  the hour is left out of the recipients of the run instead of being marked as tried.
- **Below the limit a mail takes what was never tried or what failed together**, so what keeps failing is not
  joined by later events. **The mail above the limit takes all that waits**, up to 100: when it fails, only what
  it tried first is marked, so the groups that failed before stay apart. Having no mail or no address is not a
  try: 50 or more members of a network with something waiting and no address would hold back the others until it is
  dropped, which cannot happen while every account has an e-mail.
- **What is still held back:** in the run in which a mail fails, whatever else that person had waiting, until
  the next run. A row that had already failed apart and fails again in the mail above the limit delays the
  others at most until the hour has passed. Events that were in the same mail when it first failed stay together
  for as long as it keeps failing (one with own text goes alone below the limit): a row that never failed and
  goes bad inside the mail above the limit is in that case, with all that was first tried there. Those are
  dropped 48 hours after they were queued, as is a backlog larger than 30 mails and one grouped mail of 100
  events an hour, and what waits while no mail can be delivered. A mail server that says no and one that is
  down look the same: after an outage, what was tried goes in the mails it was tried in, one after another,
  until the limit puts what is left in one.
- **The link of the mail is a signed token** with its own salt that names the network and the subscription, with
  no end of its own: it stops working because the subscription is gone. Whoever gets a forwarded mail can end
  that subscription, and nothing else. Changing `SECRET_KEY_BASE` breaks the links already sent.
- **The `GET` is empty** and the token travels after `#`, because mail scanners open links.
- **To go back**, revert the code; the new table may stay. The earlier release does not purge it when a
  network is deleted.

## ADR-126: What is open goes by the access and the key as they are now

- **Date:** 2026-12-26
- **Status:** Accepted by the sprint SPRINT-128; it touches security, so a person reviews it in its pull request
- **Context:** A stream or webhook checked and read with the configuration built when it was opened (all the
  events but `knowledge.workflow`), so a member who lost an area or a role, or was removed, kept being told of
  what happened there. A stream also kept the actor of its request, so it outlived its key. What goes out is
  the type, the area, ids and a summary of both, never content.

### Decision

- **The configuration as it is now** for the eight events, on streams and webhooks: `authorize/3` and the read
  take it from `ConfigCache`, never from what was built at opening.
- **Kept for 5 s per network and server** (`:events_config_ms`): a load is 12 queries, about 2.5 ms, and each
  delivery reads every 5 s. It keeps only what `Composition.load_config/1` answers, never the deps of a member
  or a key. The age counts from before the load, with monotonic time; a failed load is not kept; an old entry
  is never used; who needs it loads it; entries nobody uses are removed.
- **An ending is confirmed.** An entry kept from before a grant (a new member, role or area) is older than what
  has just been opened with it, and would end it. So before a refusal the configuration is loaded anew
  (`ConfigCache.reload/1`, also kept), and only that answer ends a delivery.
- **Never for a request.** A request is told apart by being answered in the process of its session; a stream
  reads later from another and a webhook delivery carries a lease. What is not surely a request is checked as
  open.
- **The key of a stream is not cached:** `TejenteWeb.Listen.standing_key/3` before each read, as for webhooks
  (ADR-124), with the permissions of the event.
- **Only a clear answer ends a delivery:** the member is not in the network, the network is not there, the
  area or claim cannot be seen, the key does not stand. An exception, a timeout or a configuration that is not
  valid reads nothing and keeps the cursor; a stream also says `notifications/events/error`.
- **A member who is gone:** a stream does what a new poll would get, so it ends when the member was removed
  and goes on in a suspended network. A webhook does what its rebuild does: it waits with its row and cursor
  while the member is not there or the network is not active. Losing the area ends both.

### Consequences

- Lost access is cut within the cache and one read, about 10 s; an ended key within one read, about 5 s.
  What was read before may still be posted again. Access that is given reaches what is open within 5 s: an
  event of those seconds may be skipped by a delivery that was not refused, as its cursor moves past it.
- Each read of a stream now costs the check of its key.
- The name of a removed member is reserved for ever (MB3), so the webhook of a removed member waits in
  vain: the screens cannot bring that member back under the same name, and nobody is left who can unsubscribe
  it. It stays until it expires.
- No migration. During a rolling update the old servers behave as before. To go back, revert.

## ADR-127: The scheduled processes take turns, by the size of the pool

- **Date:** 2026-12-26
- **Status:** Accepted (decided by Ricardo on 2026-12-26). Amends ADR-033 and ADR-075
- **Context:** Each tick holds one connection for its lock and needs others to work (ADR-033), and all the
  processes tick at the same moment. The default share of knowledge is 15 connections. v0.5.0 had 14
  processes, so one connection was left and it worked, by chance; v0.6.0 has 16. The locks took the whole pool
  and waited for connections that only they could give back, until the queue dropped them after about 5 s, every
  minute. In production no scheduled process worked: notices, expiries, imports, workflow mails. The health
  check stayed green, as it does not look at them. No test ran the processes together.

### Decision

- **A gate on each node** (`Scheduler.Gate`): a ticker asks for its turn before it opens the transaction of the
  lock, so who waits holds no connection. In order of arrival, and given back when the process ends or dies.
- **By the pool, not a number to keep up to date:** a fifth of the pool in processes at once (3 of 15) and two
  networks each (one with a pool of 2), so at most three fifths of a pool of 5 or more. More processes or more
  networks make the round longer, never wider.
- **The share of knowledge is at least 2**, as that of networks: with 1 no tick can work.
- **The test uses the pool of production.** The sandbox leaves a connection with each process that used one, so
  it fails with and without turns.

### Discarded

- **A larger default budget:** it hides the fault until there are more processes, and doubles in a deploy
  against the 100 connections of Postgres.
- **Spreading the ticks in time:** it makes the block less likely, not impossible.
- **The lock without a transaction:** a session lock does not work behind a pooler in transaction mode
  (ADR-033, SPRINT-051).

### Consequences

- Long runs that coincide, such as large imports, can make the others wait some minutes.
- The turns are of one node; the lock of each process between nodes stays as it was.
- An installation of v0.6.0 needs `TEJENTE_POOL_BUDGET=40` and `TEJENTE_POOL_KNOWLEDGE=28` until it is updated;
  they may stay afterwards.
- One that sets `TEJENTE_POOL_KNOWLEDGE=1` no longer starts, and is told why.
- No migration. To go back, revert.

## ADR-128: A network may have an AI credit of the instance, and its AI stops at its limit

- **Date:** 2026-12-27
- **Status:** Accepted, SPRINT-131; completed by SPRINT-132 and SPRINT-133. Amends ADR-120 and ADR-121
- **Context:** Whoever runs an instance wants to pay the AI of some networks up to a limit, without an open end. The
  budget of AI6 only warns, and a demand of an own key (AIK6) pays nothing.

### Decision

- **A fixed credit per network, not renewed, and one monthly cap for the instance.** With either reached the AI of
  the network stops and the network stays. It may go on with its own key; the credit left is usable again if the
  key is removed.
- **One function says who pays:** own key, then credit, then nobody where a key is demanded or the network is of open
  origin, then the instance. This amends ADR-120, where a demand stopped the calls: a credit pays them meanwhile.
  A network with credit is born with the demand on, so that the version before this one, which does not know the
  credit, stops its AI instead of paying it with no limit.
- **A network of open origin is never paid by the instance without a credit**, and its demand is not changed. This
  amends ADR-121, where the demand could be lifted.
- **The stop is in the one place every call goes through** (`OpenRouter`), checked before each call, with no
  transaction held while it travels. What cannot be read stops the call.
- **The month has a counter of its own**, added to in the transaction of each metered row: the rows of a deleted
  network are purged.
- **The reason reaches the caller.** `AskLlm` and the judge raise it instead of dropping it, so that a refused judge
  does not declare a gap, and an import waits for the AI instead of spending its attempts.
- **The instance chooses who pays for open registration** (SPRINT-132): the visitor with their key, the default, or
  the instance with a credit, so that a stranger needs no OpenRouter account. This replaces the alternative ADR-121
  rejected, "the instance paying the AI of whoever tries": its cost now has a limit, per network and per month.
- **Who pays is read again under the lock that creates** (SPRINT-132), so a change while a key is tested gives the
  result of the current mode, never a mixture.
- **The monthly cap closes registration with credit** (SPRINT-132), looking to a visitor like a full instance; only
  the instance account reads why. `networks` asks what was spent through a port (`AiSpend`) whose adapter is in the
  web, and takes a spend it cannot read as a reached cap.
- **The server never changes the published legal texts** (SPRINT-132): only the default terms cover both modes.
- **The screens count with the rule of the stop** (SPRINT-133): one pure rule for the date it counts from, equality,
  the UTC month and the order (own key, credit, cap), and one place in the web that works out the state. What cannot
  be read is said as such, and the administrators get no notice of it.

### Alternatives

- Using the budget of AI6 as a block: it is monthly, by network and an alert by design.
- Adding up the rows for the month: deleting a network would give its spend back to the cap.
- Reserving the cost before each call: the price is not known before it; going a little over was accepted.

### Consequences

- Calls at once may go a little over a credit or the cap.
- A call under way when its network is deleted may not be counted.
- When the AI stops part-way through `expect_questions`, the gaps already declared for the earlier questions stay,
  and a retry reports them as already a gap.
- A waiting import has no time limit: until the AI is back it counts as running for the end of a custody and for
  the removal of its area.
- Each call of a network with credit reads its spend (index `(network_id, at)`).
- A network that ends deletes its account (OR15), so the same e-mail may register again and get another credit; the
  monthly cap contains it.
- The migrations only add. Going back to the version before this one, a network with credit has its AI stopped by
  the demand, and a network of open origin whose demand was lifted is paid by the instance again.

## ADR-129: A network created on a screen is born with an area, and the welcome connects the agent first

- **Date:** 2026-12-27
- **Status:** Accepted, SPRINT-134
- **Context:** A network created on the web had no area, so nothing could be saved in it until somebody created one,
  which an OAuth connection may not do unless the person ticks an administration permission. And the welcome asked to
  invite the team before the network could answer anything.

### Decision

- **A first area, `general`, of the administrator**, with the default policy, in every network created from the three
  screens, in the transaction that creates it. Its id is the same in every language; its description is that of the
  page. It is an ordinary area: it can be changed and retired.
- **An input of the use cases, not a default**, so a caller that needs an empty network keeps getting one.
- **The agent first, the invitations after.** Connecting no longer ends the onboarding; entering from the second step,
  or leaving either for later, does.
- **The step where a person is is not stored.** Who has an agent in the network (a used full key or an OAuth
  connection, alive) and opens the first step with no reference goes to the second.

### Alternatives

- Ticking the administration permissions of OAuth: it gives an agent far more than saving a criterion needs.
- Adding the area to the networks that exist: they have chosen their areas already.
- Storing the step: a migration for what the keys and connections already say.

### Consequences

- `general` may become a mixed bag until somebody splits it.
- No migration. Going back leaves the area in the networks created meanwhile, as an ordinary one; a welcome under
  way goes on in the old order.
- Who had connected an agent before the welcome started goes straight to the invitations.

## ADR-130: The agent leads a new network to its first useful answer, and only the no is stored

- **Date:** 2026-12-27
- **Status:** Accepted, SPRINT-135
- **Context:** A new network answers nothing until somebody saves a criterion, and nobody says where to start. The
  agent is who the person talks to, and it already calls `whoami` on connecting. It cannot know whether an agent
  cited a source, so what counts is what the network saw.

### Decision

- **A tool, `onboarding`** (`guide`, `decline`) with `knowledge.claim.read`, and in `whoami` an `onboarding` part
  only while there is something to offer: the next result to an administrator during the first 30 days of the
  network, an orientation to who joined during 14 days.
- **Two results and no phases:** an answered search, and one of a second person. They are read from the log of
  searches at each call; audit entries do not count.
- **Only what the caller reads counts (ADR-071).** A search records which claims answered it (`answered_by`); one
  recorded without it counts for nothing: its results and candidates cannot tell which claim answered without
  letting a claim the caller cannot read decide whether a readable one counts. An answer given by a claim of a
  hidden area moves nothing.
- **An exception to ADR-071 "What others asked":** progress does look at which claims answered other members'
  searches, only through claims the caller can read now.
- **Only the person's answer is stored**, per person: `knowledge.onboarding_choices`, when they first read the guide
  and first declined it. A no is final; asking for the guide does not undo it.
- **Outside the windows the log is not read.** Inside, one query over the range of `usage_log_at` since the network
  was created, giving per claim at most two of who got it answered.
- **The guides are files of the release**, pinned by a fixture, with no text of any network.
- Narrow readings: an administrator is never offered the orientation, also in an old network; a suspended network
  offers nothing, since the no could not be kept.

### Alternatives

- Storing the progress: a write on each search for what the log already says.
- Telling by the answered flag alone: it would tell a member that somebody was answered from what they cannot read.
- Putting it in the core of the network skill: every agent that carries it would show as pending.
- Postponing for some days, progress numbers, a screen: not asked.

### Consequences

- Who ignores the offer without saying no may be offered it again in another session: `whoami` cannot know that it
  was offered.
- The choice is kept by actor id, so it stays if a member is removed and added again with the same one.
- Searches answered before this release do not count: a network already in use may be offered the first answer
  once more, inside its 30 days, and `guide` starts from what is searched after the release.
- Migration: one new table, expand only; an earlier release does not read it, nor `answered_by`.

## ADR-131: An open case moves to the approved version only when who decides in the area asks

- **Date:** 2026-12-27
- **Status:** Accepted (2026-12-27), by the sprint SPRINT-136; amends ADR-081 and ADR-087
- **Context:** A case kept the version it was born with for its whole life (ADR-081), so a case whose responsible
  left for good could only be cancelled (ADR-087), and a better version served new cases only.

### Decision

- **`workflow case-upgrade`**, by who decides in the area, for one case or every open case of a workflow, always to
  the version that rules. Nothing moves by itself, back, or to a version in between.
- **One pure rule** (`Case.upgrade/5`) decides whether a case moves and under which phase name; the preview
  (`dryRun`) and the real run share it, and both read the case, its version and its open work again under the lock
  of the area.
- **The work under way keeps its text.** It changes hands only while open, untaken and with who the old version
  named. "Reassigned by hand" is read from the history of the work: an `assigned` (other than a holder of the role
  taking it), `unassigned` or `agent_assigned` entry since it was created or last handed over. A move by an upgrade
  writes its own entry, `handed_over`, so the next upgrade still knows the work was never touched.
- **Untaken means nobody has it now.** A work taken and put back to `open`, by hand or for being late, goes to
  the new responsible like one never taken.
- **A renamed step keeps its earlier names** (`was`), which count when the next visit of a name is numbered, so the
  unique key on case, phase and visit is never reached.
- **Closing asks for the approval twice**, before anything is proposed and again inside its transaction: with a
  version that may change, the first answer can be stale. A blocked exit was already asked inside it.
- **A group call keeps which cases it takes** by `requestId` before changing any, and each case has its own
  transaction and stored answer, so repeating it after a failure finishes the same work. Those behind go first, so
  cases already on the version never keep others out of the 100.
- **A repeated group call is authorized again** while a case of it is left to do: writable network and area, and
  deciding in the area. The `requestId` answers only for its own workflow and only to who sees the area.
- **Behind is computed, not stored**: the approved number of each workflow, in one read per list.

### Alternatives

- Upgrading on approval: it would change work under way without anybody asking.
- Storing whether a work was touched: a new column for what its history already says.

### Consequences

- No migration. `CaseUpgraded` is a new event (`from`, `version`, `phase`), not followed by e-mail. A case history
  gains `upgraded`, a work history `handed_over`.
- A work under way may be closed with the rules of the new version while carrying the text of the earlier one; the
  answer of the upgrade names it.
- A case refused for lack of a responsible stays behind; more than 100 of them, oldest first, would keep a group
  call from reaching the rest, which are upgraded one by one.
- A close proposes its claim before its transaction. When the second check of the approval refuses that close,
  nothing of the work or the case is written but the proposed claim stays, as with any close that fails after
  proposing.
- **Earlier releases** load an upgraded case and follow its new version, but have neither the second check of the
  approval nor the tolerance to phases that are gone: during a rolling deploy, upgrade no case until every node has
  this release.

## ADR-132: A case names works, gaps and entities, and what hangs can be taken off

- **Date:** 2026-12-27
- **Status:** Accepted (2026-12-27), by the sprint SPRINT-137; extends ADR-081
- **Context:** A case took claims, documents and pointers only, its panel did not show them, and nothing could be
  taken off.

### Decision

- **`case-attach` takes `work`, `gap` and `entity`**, with one check of who sees each, the one `work` and
  `entities` already use. The case keeps type, id, who hung it and when; names and states are read when shown.
- **`case-detach`** by who hung it or who decides in the area. "Not hung" and "hung but not seen" are one answer,
  given before any answer about who may, so `forbidden` never says that a hidden thing hangs.
- **Each reader gets what they see**, in the attachments and in the `attached` and `detached` history entries.
  Titles go only for the types the key may read; the panel reads with the person's own rights.
- **Merged entities** are their survivor, once. Taking it off removes every id of it that hangs, with one history
  entry and one event naming the survivor, and needs having hung all of them or deciding in the area.
- **One read per type** (`get_many`), also for pointers and entities.
- **No event leaves the case**: `CaseDetached` is out of the MCP events and e-mails, like `CaseAttached`.

### Alternatives

- Copying names into the case: they would go stale and outlive the right to read them.
- Keeping a deleted entity out of the count or removing it on delete: a second writer of the case for no reader.

### Consequences

- No migration. A case history gains `detached`.
- A deleted entity, or a document or pointer retired after it was hung, stays as an id that nobody is shown nor can
  take off, and counts towards the 100 of its case.
- What a reader does not see counts towards the 100 too, as before (WF19): who hangs things until the limit refuses
  them learns how many they do not see, never their type, id or name.
- **Earlier releases** hide attachments of the new types but do not filter a `detached` history entry: during a
  rolling deploy or after a rollback a reader could get the type and id, never the name, of something they do not
  see. Take nothing off a case until every node has this release.


## ADR-133: What is said about a work is a note, kept apart from it

- **Date:** 2026-12-28
- **Status:** Accepted (2026-12-28), by the sprint SPRINT-138; extends ADR-079 and ADR-088
- **Context:** The only way to add to a work was to rewrite its description, so two agents writing at once lost
  text, and a `reason` sent with nothing to change was dropped without a word.

### Decision

- **Notes have their own table** (`knowledge.work_notes`), all in columns, never in the stored work nor in its
  history: an earlier release loads the work, and writing one rewrites nothing.
- **Who may change the work writes**; who sees it reads. A note changes nothing of the work, is taken while
  another key holds it, and only renews the lease of the holder. A closed work takes none.
- **Checked again under the lock of the area**: closing and a note are ordered by it.
- **The place of a note in its work** (1 to 200) orders and pages them, so a cursor says nothing about other works
  or networks.
- **Notes are not edited.** Their author or the owner of the area removes one: the text is deleted, the rest stays.
- **Nobody is told.** The events carry the id of the note and are routed nowhere; they only refresh the pages.
- **A `work update` with a `reason` that changes nothing is refused**, naming `work note`, also when it names fields
  or a state the work already has; decided under the lock, so it writes nothing.

### Alternatives

- Notes inside the work or its history: an earlier release could not load an unknown field (`struct!`), lists
  would load every note, and removing a text would rewrite history.
- A sequence of the database for the order: its value is shared by all networks and would show in the cursor.

### Consequences

- One migration, a new table (expand). A removed text may stay in backups until they expire.
- A rolled-back release keeps the table and shows no notes; rolling the migration back drops them.

## ADR-134: A decision is simulated by taking it and undoing it

- **Date:** 2026-12-28
- **Status:** Accepted (SPRINT-140, work `work_0fd636f4-033b-4cc4-b395-275b22a1edee`)
- **Context:** An agent has to tell its person what a decision would do before taking it. The preview of the web
  computed it apart (`Impact`) and counted something else: every link type, depth 10, any state, and the claims
  the reader cannot see. `decide` named in `effects` every claim it reached, also the hidden ones.
- **Decision:**
  - `decide` with `dryRun` runs the real decision, for claims, disputes and gaps. `Shared.Application.Simulation`
    gives it a unit of work that raises at the end of the work, inside the transaction, so the adapter rolls it
    back as after any exception. Checks, permissions, locks and errors are those of deciding.
  - Each id is simulated alone. The `requestId` is neither read nor stored.
  - Other targets (skill versions, pointers, workflow versions, access requests) are refused by the form of their
    id: some of them act outside one transaction.
  - What the decider does not see is neither named nor counted, simulating and deciding; a fixed notice is on
    every item of an action that can reach other claims.
  - The preview of the web uses the same call; `Impact`, `DependencyGraph.reach` and `ClaimStore.count_by_access`
    are removed.
- **Alternatives:** computing the effects without writing: a second copy of the rules that drifts, as `Impact`
  did. Holding the transaction open until the person answers: locks held on a person.
- **Consequences:** A simulation holds the locks of the areas it reaches while it runs, so the preview, a read
  before, now takes them and is slower on a claim with very many dependents. A simulated approval costs one
  embedding. Whatever a decision writes must go through its unit of work, or a simulation would leave it.
  Something may change between simulating and deciding. The answer of a `requestId` stored before this change
  is returned as it was, hidden ids included: over MCP it goes only to the actor who got it then.

## ADR-135: An archive or a rejection can be undone for seven days

- **Date:** 2026-12-28
- **Status:** Accepted (SPRINT-141)
- **Context:** An archive or a rejection taken by mistake had no way back: proposing the text again made another
  claim, with another id, without its links nor its history, and left the dependents suspect.
- **Decision:**
  - `decide` with `undo` takes back the last decision of a claim, checked again under the locks, when it is an
    archive or a rejection at most 7 days old (from its event; not configurable). It takes the permission of that
    same decision now.
  - The state is not restored blindly: it is worked out from the causes. The events of the network are walked
    again, with the links as they were at each one (also before a merge moved them) and what each claim held,
    which is what a link made meanwhile passes on; a cause counts while it has not been lifted at its root
    (renewed, dispute closed, archive taken back). Its dependents lose only the cause of that archive.
  - It is recorded with new events; nothing is removed from the history. The previous state is carried by the
    decision since this ADR, so what was decided before cannot be undone.
  - A rejected proposal returns with the gaps that are still free; the example the rejection left in the guide of
    the area is removed by the id it now carries.
  - Who was told of the decision and still sees the claim gets a rectification. Followers get no generic notice,
    and a rejection undone is not in the change feed: rejected proposals never were.
  - An undo is not undone: the decision is taken again.
- **Alternatives:** a soft state before the archive takes effect: every reader would have to know it. Compensating
  by hand (propose again, relink): loses id and history. Restoring the stored copy of before: would overwrite what
  changed meanwhile.
- **Consequences:** Undoing an archive costs one embedding and reading the link and cause events of the
  network, both before the locks. The walk relies on every link being written with `LinkCreated`, and does not
  pass down what an earlier undo gave a claim on its return (`returned` in `ClaimMarkedSuspect`). It reads nothing
  from the events a deletion emptied (EN21): what reached the claim only through a deleted claim is not seen, nor
  what happened to the survivor of a merge when the claim merged into it was deleted later. A change of
  the claim's own source while it is archived is not seen by the undo: an import only checks claims that stand,
  and nothing records it. A change taken back from a rejection may no longer fit its claim: the answer says so
  and whoever decides judges. Merges, approvals,
  renewals, disputes, closed gaps, skills, pointers, workflows and access requests are not undone. An earlier
  release skips the new events and ignores the new field.
- **Risk, during a rolling deploy:** a node of an earlier release that applies the tray change of
  `ClaimRejectionUndone` or `ClaimArchiveUndone` recomputes nothing and drops it, so the stored trays may lack
  the returned proposal (when no gap came back with it) or its expiry line. Nothing rebuilds them for that: they
  recover at the next change their source follows, when the key's access changes, or with «Rebuild» in the
  event delivery page of the administration.

## ADR-136: Packages are opened in memory to compare them, and a retired version shows its content to who had it

- **Date:** 2026-12-28
- **Status:** Accepted (SPRINT-142, work `work_c7452bef-e660-49a9-aef5-cb2fd9efe63a`)
- **Context:** An agent has to tell its person what really changes before updating a skill, and nothing in the
  project opened a package: `publish` takes any file. The bytes are not trusted. `:zip.unzip` expands whatever
  comes (194 KB to 200 MB, also declaring 10 bytes), rewrites paths, accepts repeated names and raises on
  garbage; `:zip.list_dir` gives no real size. `List.myers_difference` has no bound (9.9 s for 6,000 different
  lines a side). And a retired version is no longer delivered by `install`, while its sha256 is shown to everybody
  who sees the skill.
- **Decision:**
  - **A reader of its own** (`Skills.Application.PackageReader`), zip and text only: the central directory is
    parsed and each entry expanded with `:zlib.safeInflate`, counting every chunk against 50 MB and 2,000
    files per package, constants. No size or count of a header is believed.
  - **A zip is read only with one possible reading:** every byte belongs to one known part (a local header,
    its data, the exact descriptor of that data, the central directory, the zip64 record of 56 bytes and its
    locator, the end record, its comment, the zeros `tar` pads with), and every part says what the others say.
    Only the last end record counts. Unreadable: entries that share bytes or leave any between them; a local
    header, a zip64 extra or a Unicode path extra that says another thing than the directory; a size, a CRC, a
    number of entries or a disk number that is not the real one; a signature of an end record in a comment or a
    name; bytes after the end of a stream; a directory with data; stored data a reader could cut as the zip
    arrives (a descriptor inside it whose CRC or size fits what came before); and names that `unzip` rewrites
    (control characters, a trailing `;number`); an extra that `tar` makes a symlink from (0x6C78). What is listed is then what an unzip would write, whether it
    goes by the directory or reads the zip as it arrives. Ordinary zips of `zip`, Python, `git archive` and
    Finder are pinned by a test.
  - **No two entries land on one file:** names equal after NFC and case folding, or once `..` is dropped or
    resolved, and a file that is also a folder of another, are refused as a repeated path, or the order of
    the entries would decide what is written without the diff showing it.
  - **Limits known:** the `Icon\r` file macOS makes for a folder with its own icon makes the zip unreadable by
    the rule of control characters; a change of only the execute permission is not reported; names that are
    not UTF-8 show as `\xNN`.
  - The `__MACOSX` forks of Finder follow the root folder and do not decide it. Lengths are counted in code
    points: a grapheme has no bound.
  - **Nothing is written, run or kept expanded.** The vault is read before the transaction that records
    (ADR-009).
  - **The line difference is our own** (Myers), with a bound on the differences and a budget of work for the
    call, so time does not depend on what the package holds.
  - **The content of a retired version** (lines, sizes, sha256 of files) is given to who received it with
    `install` or `setup`, who published it and who governs the skill. A `report` is no proof, as anyone who sees
    the skill can send it. Others get names and kinds of change.
  - A pending version is compared as it is downloaded by `get`, with the same record; a rejected one is not.
- **Alternatives:** `:zip` in a process with a memory limit: it still does not tell overlapping or hidden
  entries. Trusting declared sizes: they lie. Refusing only the hiding tricks known: each
  reader of zips differs, and the next one would pass. Opening packages at `publish`: what is already stored would still
  have to be read with care. Showing retired versions to everybody who sees the skill: it would give back what
  was taken away.
- **Consequences:** A call may hold two expanded packages, up to 100 MB. Formats other than zip and text, and
  zips with data before them or with unlisted bytes, only say that they changed. A retired version delivered with
  no record (a suspended network keeps none) shows only names. A script with no known extension and no `#!` is
  not marked, and a renamed file appears as removed and added.

## ADR-137: A work waits for others, and says only that it waits on what is hidden

- **Date:** 2026-12-28
- **Status:** Accepted (2026-12-28), by the sprint SPRINT-144; extends ADR-079 and ADR-081; one exception to ADR-071
- **Context:** Order between works lived in descriptions: agents started what could not be done yet, and nobody
  was told when it could.

### Decision

- **Dependencies have their own table** (`knowledge.work_dependencies`), never in the stored work nor in its
  history: an earlier release loads the work and shows no id it should not. Rows are never deleted; they are the
  history that `get` shows and the record of what was told.
- **Waiting is computed on reading**, never a state. An agent is refused unless the person asks (`startAnyway`);
  the person on the web is asked to confirm (SPRINT-145, WK43): the screen sends what the person was shown, and
  the core compares it under the lock of the area, so a screen left open or a dependency added meanwhile asks
  again. A caller that sends nothing to compare, other than a key, starts it as before.
- **One lock of the network for dependencies**, taken with that of the area only by a call that adds one; circles
  are checked under it.
- **Notices are decided after the change is saved**, never inside its transaction: of two closings at once, the
  later sees both. The request id of a notice comes from the dependencies it is about, the send is checked again
  under the lock of the area, and the process `work_dependencies` does what was cut short.
- **The exception to ADR-071:** a reader of a work that waits for something they cannot see gets `waiting: true`
  and `waitingOnHidden: true`, and its people get a notice that it is free or, if that will never be done, that
  «something you cannot see» will not. Nothing else: no title, area, id, number, date or history. One notice of
  being stuck, however many hidden works end: who was told is written with the notice, under the lock. So that
  the limit of 20 tells no number, it counts only what who declares them sees. The reason of a change of
  dependencies is free text: it is read only by who sees every work of that change.
- **A dependency whose work is gone holds nothing back.**

### Alternatives

- Saying nothing of hidden dependencies: the work would be refused with no reason anybody could act on.
- A `waiting` state: every closing would have to change other works, in other areas.
- Dependencies inside the work: an earlier release could not load an unknown field.

### Consequences

- One migration, a new table (expand). Rolling it back drops it.
- While an earlier release runs beside this one it starts waiting works, sends no notice of a closing it makes
  (the process of a new node does) and drops the two new events for its trays; a network it deletes keeps its
  rows until the purge at boot of a new node.
- A case only goes back by the blocked exit of a phase (WF3), which closes its work as `obsolete`: who waited
  for that visit is stuck. A branch and `next` only go forward, to another work.
- When the holder of a role who took off the last dependency is left out of the notice, each other holder gets
  a handoff of their own, which stays for them after one takes the work.
- The process `work_dependencies` reads at each tick the dependencies not yet resolved nor told: a mark written
  by the closing would avoid it, but an earlier release would not write it.
- A dependency that who manages the work cannot see cannot be taken off by them; `startAnyway` still starts it.

## ADR-138: `catch_up` compares two states, and goes back five minutes

- **Date:** 2026-12-28
- **Status:** Accepted (SPRINT-146)
- **Context:** An agent that comes back has to know what changed in the criteria. `history` tells one claim or
  one area event by event, `pending` only what waits for the caller, and the MCP events need a connection that
  stays. Event positions (`seq`) move with what the caller cannot see, and a change is dated before its
  transaction ends.
- **Decision:**
  - Each claim saved since `since` is compared with its last snapshot at that date. One read of `claim_states`
    (new index on `(network_id, recorded_at, id)`), one of events and one of disputes; texts are loaded only
    for what is shown.
  - `nextSince` is the time of the answer less **300 s**. A write transaction holds its connection 15 s at most
    (the default of the pool, not raised for claim writes); the rest covers clocks of nodes a little apart. It
    is a constant: it depends neither on `seq` nor on whether something hidden is being saved.
  - A claim with no snapshot at `since` is new only if its first one says it was proposed, or is version 1
    valid from at most those 300 s before; otherwise it is older than its snapshots or was imported, and its
    state before is taken from its events.
  - **Compared with more than the state at `since`.** Since `nextSince` goes 300 s back, an answer may have
    told a state saved after it: comparing only with the one at `since`, a change taken back after being
    told would never be told (an archive undone, 10 % to 15 % and back, a claim published just before the
    first call and archived later). So each claim is compared with the state at `since` and with each one
    saved in the 300 s after it, one per instant, in the same read. Which of them was told is not kept: every
    kind it differs in from any is told, the text before and the area it came from taken from the latest
    that differs in that. Telling only what differs from the latest one would lose an expiry followed by a
    move that nobody asked between. Within those 300 s what was put in doubt and cleared, or created and
    archived, is therefore told; away from them it is not.
  - **Compared with what the calling key left.** A key knows the state after each of its own writes, and a
    person may take one back long after `nextSince` covers it: compared only as above, `catch_up` answers "no
    changes" and the agent goes on believing its archive stands. So each claim is also compared with the state
    after each event of the key since `since`: one read more (`states_at`), one state of each different area,
    visibility, state and text, those the reader may see. A claim whose changes are all the key's is left
    out as before.
  - A claim born since `since` is told and counted as `new` before `changed`, `moved` and `valid_again`, not
    before the kinds that say it cannot be taken as good.
  - Stored events may be old or purged: every field read from them is optional.
  - One saved out of the reader's sight within those 300 s may have been so when they asked, and then
    nothing of it was told while `nextSince` went past what had changed before: it is also compared with
    nothing, and told as `new` when it is back.
  - One out of sight at `since` and archived now is told as archived: the reader may hold it from before it
    left, and nothing says whether it did.
  - A claim is left out only when the calling key has events that explain every one of its changes and no
    other author has any. A change with no event is told. What the key's archive of a base, or its dispute,
    puts in doubt in claims of others is a change of the key too: the events of the cascade carry its
    `via_id`. So that key is not told by `catch_up` that they became `in_doubt` (`decide` names them in its
    `effects`); another key is.
  - A reason comes from the last event that could have made the change; a cause whose root is hidden is not
    told, as in `history`.
  - What the reader does not see today is not told, and a state before that they could not see counts as none:
    the claim is new, with no text before nor reason.
  - The pages of an area are computed up to the latest save shown in the first one, kept in the cursor with the
    period. What is saved later comes with the next summary.
  - Dates are ISO 8601 with offset. Only the summary gives `nextSince`.
- **Consequences:**
  - A change may be told twice within the five minutes.
  - A key that changes a claim and puts it back itself may be told `changed` if somebody else also touched it
    (a renewal, for instance).
  - Dates depend on the clocks of the nodes: what a key left is found by dating its events against the saves.
  - An `other` the archive cascade reaches ends `suspect` (or `expired` if it was before the dispute), never
    active; the state the key left is read as `disputed`, so a later dispute of it is not told, and other
    changes are.
  - What the agent learns elsewhere (a detail asked later than the summary, `get_claim`, `search`) is not
    tracked: a state seen only there and taken back before the next summary's `nextSince` window is not told.
  - A transaction longer than 300 s (none today) or a node whose clock is that far behind could lose a change.
  - The work grows with the claims saved since the date, at most 90 days; the queries do not.
  - One migration, an index built concurrently (expand). Rolling it back drops it.
  - Core 5 of the network skill, not important: agents get it as any new version of the skill.

## ADR-139: `who_knows` says who wrote, and what was asked about a gap stays in its events

- **Date:** 2026-12-28
- **Status:** Accepted (SPRINT-147)
- **Context:** An agent with no answer could leave a gap, but not say whom its person could ask, and the owner of
  a gap saw the question without why it was asked nor who might know.
- **Decision:**
  - **Who wrote, not who knows most.** No profile, score or ranking: the responsibles of the entities named,
    then who proposed the claims close to the question or a version of them, the latest first, then the owner
    role. An import is nobody's writing, a move makes no author and approving is not knowing.
  - **Only what both read.** A claim counts for a person when the caller reads it and the person reads it today,
    so who is left out tells the caller nothing about what they cannot read. An area id is not looked up: an
    unknown one answers as a hidden one.
  - **It sends and writes nothing.** It prepares the arguments of `handoff` and `report_gap`, only those the key
    could send, and registers no predicted gap: asking whom to ask is not asking the network.
  - **`context` and `mayKnow` are read from the events** of the gap, not stored in it: no migration, the gap an
    earlier release loads does not change, and what was written before is read too. Only who decides the gap
    reads them, without who asked. A context with data its area does not keep is hidden on reading, not refused
    on writing, so `report_gap` never fails for it.
  - **`mayKnow` takes members only.** Whether one reads the area is not checked: the refusal would tell it.
- **Consequences:**
  - A person named who leaves before the gap is reported makes `report_gap` refuse, saying to leave the id out.
  - Only the 50 closest claims are counted, and the answer says when there were more.
  - They are looked for among 200 rows of the index. Hidden claims in a readable area take some of them, as they
    already do in `search`: with about 200 closer than the visible ones, a person may not come out.
  - With no area for a gap, none is ready while an area the caller sees is retiring: what `report_gap` would
    infer is not told.
  - A member whose name is the actor id of another leaves that other without a prepared handoff, since `handoff`
    reads `to` as either.
  - The hourly limit of handoffs is not foreseen: a prepared one may be refused for it.
  - A question for a gap is recognised by its form (one question mark, three words): a topic written as a
    question passes.

## ADR-140: A dispute is closed with its claims in the state they are in

- **Date:** 2026-12-29
- **Status:** Accepted (SPRINT-152)
- **Context:** Archiving or merging a claim with an open dispute is allowed and leaves the dispute open, and then
  neither answer could close it: both asked every side to be `disputed`.
- **Decision:**
  - Archiving keeps leaving the dispute open: undoing an archive relies on it (DE21) and somebody still has to
    say who was right. Only closing changes: each side is read inside the locks and only one still `disputed`
    goes back.
  - Upholding against a claim already archived or merged archives nothing and gives no cause.
  - The causes are cleared from the claims that hold one, looked for by the dispute and not by the links: a merge
    moves the links to the survivor, and a claim deleted with an entity (EN22) takes them with it, wherever it
    was between the dispute and what depended on it. They are read again under the locks of their areas.
  - An archive confirmed by an upheld dispute is not undone (DE27). No `ClaimArchived` says it, and the dispute
    keeps no outcome: `undo` looks for a `DisputeResolved` with `upheld`, of a dispute about that claim, written
    after its last archive. No new field and no new payload.
- **Alternatives:** closing the dispute by itself on archive or merge: nobody would say who was right, and an
  undone archive would come back without its dispute. Refusing to archive a claim in dispute: the owner loses the
  quickest way to stop using it. A field in the dispute or in the event: it would not tell anything the order of
  the events does not.
- **Consequences:** Nothing stored changes: disputes already stuck are closed by deciding them. `undo` reads only
  the streams of the claim's closed disputes, after its other checks, so an expired window answers
  `undo_expired` also for a confirmed archive. An archived claim that was disputed returns with what the record of
  that dispute says it was before, so an expired one comes back expired (DE21). The history page tells whether a
  dismissed claim stood from the order of its own events.
- **Limits:**
  - A dispute upheld about a merged claim does not touch the survivor.
  - When the disputed claim is archived by upholding, the effects do not name what is freed only of the other side's cause.
  - No index holds the causes: closing goes through the claims of the network inside the database, and only those
    that hold one are loaded and locked.
  - Of a duplicate whose other claim was archived, Decidir says that there is nothing to merge only to who sees
    that claim. To the others it keeps saying to merge, so as not to tell them.
  - When an entity deletion emptied the resolution (EN21), it no longer stops the undo.
  - The resolution is looked for from the date of the archive: clocks of two nodes that differ can hide it.
  - An earlier release, during a rolling deploy, still allows the undo of a confirmed archive.

## ADR-141: An external system is confirmed by a PIN and a test, and only checked public addresses are called

- **Date:** 2026-12-29
- **Status:** Accepted (SPRINT-148)
- **Context:** A workflow will be able to tell a system outside Tejente about a case and ask it for a phase
  (SPRINT-149 and 150). Who may name such a system, and what stops an address from reaching the inside of the
  installation, has to be settled before anything of a case leaves.
- **Decision:**
  - A module `ExternalSystems` of `knowledge`, with its own tables and no events: its history is one of them.
  - Administrators by membership only, asked to the port `Administrators` on each use case, not taken from
    the actor built when the page opened. An agent key is refused before anything is read.
  - A system holds the values in use (`confirmed`) and those that wait (`draft`). Both together is a change not
    yet confirmed: the state says pending, and whoever sends reads `in_use/1`. Fewer areas cut `confirmed` at
    once. Enabling moves `confirmed` back to `draft`, so nothing is sent until a test.
  - The PIN goes before the test, so no request leaves for an address nobody vouched for. The test asks for
    exactly 200. The limits are those of the one-time secrets, save that per system they count by day, since a
    system lives on.
  - The address is sealed like the secret, as it may carry a key: AES-256-GCM under `:event_secret_key`,
    bound to network and system.
  - The test is made with no transaction open, and what was tested is compared again before `active`.
  - The sender writes the request itself over `ssl`: resolve once, check every address with
    `Tejente.Shared.PublicAddress` (moved from the mail of networks, which now uses it too), connect to that
    address with SNI and certificate checked for the name, read only the status line.
- **Alternatives:** an HTTP client library: it resolves again when it connects, follows its own rules on
  redirects and reads the body. Keeping only one set of values and stopping the system while a change waits: a
  change of address would cut what works.
- **Consequences:** SPRINT-149 sends with the same `Sender` and `Signature`, only to `in_use/1`. The pages of
  the socket now read the peer address and `x-forwarded-for`, to limit PINs by IP as the other pages do.
- **Limits:**
  - A system cannot be deleted, and a change that waits can be completed or written over, not discarded. A new
    secret that waits cannot be taken back.
  - The 20 systems count the disabled ones.
  - With `TEJENTE_WEBHOOK_ALLOW_PRIVATE=true` neither the address nor `https` is checked, for every network
    of the installation.
  - As with the rest of what is sealed, another `:event_secret_key` leaves addresses and secrets unreadable.
    They are kept as they are, and read again with the old key; otherwise the address is written again and a
    new secret comes with it.
  - The sender tries one checked address, an IPv4 one first: another that would answer is not tried.
  - The limits of PINs and tests are counted inside each network: an e-mail address or an IP that administers
    several has them in each one.

## ADR-142: A notice is queued with the event as ids, and the case is composed for the system when it is sent

- **Date:** 2026-12-29
- **Status:** Accepted (SPRINT-149)
- **Context:** A workflow tells external systems what happens in its cases (SPRINT-149). What leaves cannot be
  called back, the path of every event must not get heavier nor break, and SPRINT-150 will add to a notice
  links that are only of that delivery.
- **Decision:**
  - `notifies` belongs to the version and is kept in its own column, `workflow_versions.notifies`, not in
    `data`: the release before loads the version.
  - `Context.emit` queues through `NoticeQueue`, as the mail subscriptions do, in a savepoint: the event, the
    case, the system and a number by case. Events that are not of a case or work cost nothing; the others one
    read of what the version tells.
  - The case is composed when sent, from the areas the system is allowed. No actor is asked: each thing is
    taken only when its own area is one of them; a claim also when its visibility is `public`, `internal` or
    the default of its area, and a document when it was never restricted. What is left out leaves no trace,
    so the bytes are the same as without it. E-mail addresses are removed from every text at the end, but from
    the values somebody sent through a form (FM51, ADR-152).
  - A claim goes only in the states `search` answers with by default (`Claim.answer_states/0`, shared with
    it), with the same marks but no text of a dispute or of a cause, which may be of another area. A gap goes
    while open, proposed or resolved; a pointer and a document while active; a work with its state.
  - Addresses are found by `Domain.Addresses`, not by one expression for a whole address: a match that
    starts at a local part misses one that follows another at sign. The text is cut once into tokens; at every
    at sign the domain is read forwards and, when it is one of an address, the local part backwards up to a
    separator or to what was already taken. Invisible characters are read over. A name of one word after the
    at sign stays unless it is `localhost`, or `react@18` and `pkg@latest` would go. A property test mixes
    addresses, things to keep and joiners.
  - `pending` says, from the version in force and the waiting one, which systems get case data and which
    stop: who approves decides that data leaves the network.
  - The queue is a table and also the log. A row is claimed with `FOR UPDATE SKIP LOCKED` and a lease of 60 s,
    and the call is made with no transaction open. Delivery is at least once.
  - A run sends each system on its own (at most 10 calls at once, 20 notices each, none begun after 30 s)
    and stops a system at the first notice that finds it down or cannot be sent; one it refuses with a status
    that is not 5xx, 429 or 408 lets the next one go on. A never tried notice is claimed before a tried one. Only the calls run apart: the run does all the reading and
    writing, so it takes the one connection by network that `Scheduler.limits` counts. Waits of 1, 2, 5, 15, 30, 60, 120 and then 240 minutes, the last try just
    before 48 hours; any success brings forward what failed because the system was down.
  - Disabling and enabling drop what waits; fewer areas drop what waits outside them. The sender also reads
    the system and the area again before each one.
- **Alternatives:** storing the composed notice in the queue: it would keep texts of cases for days and send
  what has been taken away since. Composing with the view of a network member or of the system actor: it
  would tell what the system's areas do not hold. A subscriber of the event bus: the workflow events of the
  cases are not contracts, and the mail subscriptions already solve it in `emit`.
- **Consequences:** SPRINT-150 composes the body of each delivery, where its links fit, and can queue a phase
  for its system whether or not `notifies` names it. A process `external_notices` joins the scheduler, so a
  notice leaves within `TEJENTE_JOBS_INTERVAL` of its event, and with `0` none leaves from that node.
- **Limits:**
  - What was sent cannot be called back; a server that dies between sending and marking sends it again.
  - Order is not promised: the notice says when it happened and a number that grows within the case, with
    gaps.
  - During a deploy, an event handled by a node of the previous release queues nothing.
  - A version revised by the release before loses its `notifies`.
  - A text is left as written but for e-mail addresses: a name or a fact of another area that somebody wrote
    into a note or a title of an allowed area goes with it.
  - A run is bounded by its slowest system, so another one waits for it at most about 40 s.
  - A delivery being sent cannot be sent again until its 60 s lease ends.
  - A reason a case stalled for names a member; one who is no longer a member stays as an id.


## ADR-143: A phase of a system is answered with a code that reaches its work only

- **Date:** 2026-12-29
- **Status:** Accepted (SPRINT-150)
- **Context:** A phase may be done by a system outside Tejente, which has no account and no MCP. It must add
  information, close its work so the case goes on, or say it is blocked, and nothing more.
- **Decision:**
  - The notice of the phase carries three addresses and one code, sent in `Authorization`. The code is the
    HMAC of network, system, work, visit, delivery and generation, with a key derived from the webhook key for
    this use only. It is not stored: it is computed when the notice is sent and when an answer is checked, so a
    retry carries the same one. It names its network, which is checked against the signature, and every read
    runs under row level security for it.
  - The answer is not an actor: no role, permission or member, and never the system actor. It is named in the
    history by the system's id, with a kind of its own, and the use case reaches the work of the delivery only.
    Close and block go through the same checks as a person's; a phase that needs approval is for a person.
  - Code and work are checked again under the lock of the area. A close and a block are remembered by delivery
    and generation; a note by the id its sender gives, and the same id with another text is refused.
  - `notifies` asking for the event that enters the phase gives one notice, the one with the links: two would
    carry the phase twice or once without them.
  - Who decides in the area is told when no answer will come. The notice is marked in the transaction of the
    handoff, so two servers tell once. A phase the system said is blocked is not told again.
  - For the release before: the version keeps a system's phase as the responsible of a person with the id of
    the system, and which phases are a system's in `workflow_versions.systems`; a work keeps it in
    `work_items.system`. The new columns of the deliveries are nullable.
  - The limits (60 by code, 20 wrong by address, a minute) are kept in the memory of each server. A code is
    counted by its delivery and generation once verified, and only its canonical encoding is one; an address
    is kept as a hash. A wrong code is counted and judged in one step.
  - The endpoint has its own closed list of refusals: no message of a use case reaches it.
  - The log keeps the notice of a phase by `expires_at`, which asking again renews, and until XP11 looked at
    it. A handoff that cannot be sent is postponed (`tell_after`) so that it holds back no other.
  - A work of a system that waited for others is started by the network when it stops waiting, only while
    its code lives: with the system disabled or past the 7 days it stays open, and the owner has been told
    or will be.
  - "Send again" locks as who holds a work does: the area of the case, the work, then the notice.
- **Alternatives:** an API key or account for the system: it would give it what a key reaches. A token stored
  by delivery: a secret to keep and to erase. The code in the address: it would be in every log on the way.
- **Consequences:** The sender of notices also finds the unanswered ones. Changing the webhook key ends the
  codes that are out, and `case-resend` gives new ones.
- **Limits:**
  - Whoever has the code can answer until it ends.
  - During a rolling deploy, a node of the previous release reads the phase as one of a person who is not a
    member: a case that reaches it there is left stalled, naming the id. A work of a system shows there as
    unassigned, and somebody may take it; then it is not the system's any more, but the column stays, so if
    that node later leaves it unassigned the system holds it again. It sends a phase notice without links and
    this release sends it again with them. A version it revises loses that its phases are a system's.
  - The limits count by server, and the address of a request is the one `x-forwarded-for` says, which only a
    proxy that overwrites it makes true.
  - The list of deliveries is purged after 30 days; `case-resend` still works.
  - Invisible characters other than NUL are kept and checked as in what a person writes.

## ADR-144: The address and the trust of a system leave the entities

- **Date:** 2026-12-29
- **Status:** Accepted, by the sprint SPRINT-151
- **Context:** The address of an external system is in Settings > External systems, confirmed by a PIN and a test
  (ADR-141). An entity of kind `system` also asked for an address and a trust that nothing ever used.

### Decision

- The entity tool, the page and the use cases neither take nor show `webhook_url` and `trusted`. A call that
  carries either, whatever its value, is refused before anything is read and says where it is done. The history
  of earlier releases is shown without them.
- The kind `system` stays, with no fields of its own. Changing its type or merging it asks for nothing more
  (EN34).
- The fields stay in the struct, and what is stored stays: no update, merge or type change erases it, so that
  the release before reads the same rows. Deleting the values and the fields is a contract step of a later
  release.
- Nothing is copied to Settings: an address nobody confirmed must not become active.
- `knowledge.entity.trust` stays declared, so that no stored key fails, gives nothing and is offered in no group
  of the key screen. A stored key that has it loses it when its permissions are saved on the web.

### Consequences

- A client that still sends `webhookUrl` or `trusted` gets a refusal.
- **Limit:** a system with a stored address or trust that moves to a type that is not `system` keeps both. The
  release before refuses to edit such an entity (`webhook_url does not apply`), except to give it a system type
  again: it matters only in a rolling deploy or a rollback.

## ADR-145: An idle network loads no configuration, and the ticks of a round share it

- **Date:** 2026-12-29
- **Status:** Accepted by the sprint SPRINT-158; it touches who receives notices, so a person reviews it. Amends
  ADR-073 (the poll) and ADR-127 (when the processes tick)
- **Context:** A network where nothing happened loaded its whole configuration at every poll of its trays (every
  5 s on every node) and at the tick of each of the 18 scheduled processes: about 30 loads a minute.

### Decision

- **The poll asks before loading** (PF12): changes waiting, a tray not ready, or an instant of a tray that has
  passed since it was computed. One read, as the tenant role like any other.
- **A tray whose instant has passed is computed at the next poll.** Until now the poll computed it only if a
  change waited too: otherwise `pending` read the tables and asked for it, or `pending_verify` found it within
  the hour. An instant that was already past when the tray was computed does not count, or it would be computed
  at every poll.
- **One round of ticks, one configuration** (PF13): `Scheduler.Round` keeps the deps of each network while ticks
  are under way or waiting their turn, at most 30 s from before their load. Who asks while it loads waits for
  that load. It is dropped when the last tick ends or dies, when the run of a network does not end well and after
  `access_expiry` closes a grant, the only scheduled process that writes what the configuration carries.
- **The ticks of one interval fall on the same instants of the node**, or their rounds would drift apart and
  each would load on its own. The interval does not change; a tick waits from half of it to one and a half after
  the one before, and the first one after a start too.
- **Never for a request** (ADR-126): only `Scheduler.tick/2` reaches the round. `ConfigCache`, the trays
  processes, the mail of each workflow subscription and the screens load their own, as before.
- **One rule for every process** (`Deps.deciding/3`): a shared configuration may say whether there is something
  to do, and nothing is written, told or dropped with it. A process looks with it and, when it finds something,
  loads the configuration of now, with no transaction open and no lock held, and looks again with that one. Most of
  what these processes do is not tried again (a notice dropped, a delivery dropped, an owner told once, a claim
  marked as warned, the subscribers of an event), so the rule does not ask which of them could be.

| Process | What it does with a configuration |
|---|---|
| `deliver_notices` | current: it drops the notices of what is not seen any more |
| `expire_claims` | current: who hears of the event is filtered, and `expiry_warning` sets the horizon; a claim already warned is nothing to do |
| `escalate_disputes` | current: steward, owner, deadline of the area and subscribers |
| `purge_subscriptions` | shared: it deletes by date, no configuration decides |
| `run_imports` | current: an actor or an area it does not know would spend an attempt |
| `index_claim_aliases` | current once a claim lacks its aliases: whether they are on, and what calls the model |
| `expire_documents` | current: the event and the notices of the retirement |
| `expire_handoffs` | current: the event of the removal |
| `work_overdue`, `case_overdue` | current: the owner of the area is told once |
| `work_dependencies` | current: who is told is written as told |
| `skill_follow` | current: audience, who sees the area and its owner; only a skill with something to tell counts |
| `pointer_health` | current when a pointer may age, be told or get its gap, or lacks its vector; if none, the pass writes nothing with the shared one |
| `access_expiry` | current: the event and the handoff to who had the grant |
| `pending_verify` | current: a tray rebuilt with who was there before would hold what they cannot read |
| `expire_secrets` | shared: it destroys by date and writes the audit, no configuration decides; it works inside one transaction |
| `workflow_mails` | current to end a subscription; each mail reads the configuration again, as before (ADR-125) |
| `external_notices` | current: the area of the case (or the delivery is dropped for good) and the owner told of an unanswered phase; expiring, requeueing and purging go by date |

### Consequences

- What a shared configuration cannot see yet, up to 30 s (a new area, owner, audience or a longer
  `expiry_warning`), is found by the next tick: nothing was written for it.
- A process with something that stays to be done loads at each of its ticks: an import that waits for the AI, a
  claim that cannot be indexed, a pointer past its days whose owner answered and did not verify it.
- A change made while a process runs, after it loaded, counts in its next run, as when each run loaded its own.
- A tick that ends more than half an interval after its instant skips to the one after: with 60 s, one that ends
  35 s late runs again at 120 s.
- A configuration that is not valid is told at each poll only when the trays have something to do; the scheduled
  processes keep telling it at every tick.
- The round is of one node. No migration. To go back, revert.

## ADR-146: What a list filters by is also kept by triggers where an index can be entered

- **Date:** 2026-12-29
- **Status:** Accepted by the sprint SPRINT-157; it changes tables of production, so a person reviews it
- **Context:** Under row level security only leakproof conditions enter an index. `->>` and `@>` are not, so the
  list of handoffs and the open works of the claims a search found read every row of the network, with or without
  an index on the expression (`docs/PERFORMANCE.md`, "Plans at volume").

### Decision

- **Columns for the handoffs** (`sender`, `recipient`, `expires_at`) and **a side table for the claims of a
  work** (`work_claims`), beside `data`, which stays the object.
- **Triggers write them, not the application.** The release before knows nothing of them and keeps writing during
  and after a deploy or a rollback; with triggers no row it writes is missed, and no flag has to say when the
  fill is complete on several nodes.
- **An unfilled row says so** (`expires_at` NULL, `claims_linked` NULL) and the query also reads it from `data`,
  through an index of its own. Right with none, part or all of the rows filled; fast once filled.
- **The fill is a migration** (`20270124100000_query_columns_fill`), so a deploy needs no command after it. Row
  level security holds back the owner of the tables too and nothing in this schema lists the networks: they are
  read in one short transaction that lifts it for the owner (`NO FORCE`, then `FORCE` again), which nobody else
  sees; it takes an exclusive lock on the table while it reads,
  asked for a second at a time and up to 60 times, so that a long read does not hold back everybody else. The rows are written as each network, in batches
  of 500. A row that cannot be filled is logged and does not stop the deploy.

### Rejected

- **Generated columns** (`GENERATED ALWAYS AS … STORED`): no trigger and no fill, but adding one rewrites the
  table under an `ACCESS EXCLUSIVE` lock, against zero-downtime migrations; the end of a handoff cannot be one
  anyway (reading a timestamp from text is not immutable).
- **A command of the operator** for the fill: it was built first, and a step after the deploy is one somebody
  forgets.
- **Written by the application**, read only when full: rows of the release before would be left behind.
- **Marking the operators leakproof** or loosening row level security: a decision of security.

### Consequences

- Every write of a handoff or a work fires a trigger; a save that does not change the links of a work writes
  nothing in `work_claims`. The triggers read the shape `Codec` gives `data`: a change of that shape changes them.
- The handoffs somebody wrote in (`writer`, the limit by hour) still read every handoff of the network:
  containment in a list of messages would need a second side table. Left for another sprint.
- To go back, run the release before: it ignores the columns, the table and the triggers may stay.

## ADR-147: The search by words reads a table of words

- **Date:** 2026-12-29
- **Status:** Accepted by the sprint SPRINT-175 (option 2, chosen on 2026-12-30); it changes a table of production, so a
  person reviews it
- **Context:** The GIN index of `lexical_index.tsv` is not used by the role of the application: `@@`
  (`ts_match_vq`) is not leakproof, so it cannot enter an index under row level security, also when every other
  index is dropped. The owner, with no policy, uses it (a rare word: 0.45 ms against 42 ms). The plan is a
  `Seq Scan` of the rows of every network: in the large network of the measurement 107 908 rows and about
  0.9 s for a search. A btree led by `network_id` already exists (`lexical_index_area`,
  `lexical_index_claim`); the planner takes it when a network is a small part of the table and not here, where
  one network is most of it, so no other btree by `network_id` alone would help.

### Options

1. **Leave it.** The cost grows with the words of all the networks only while the planner prefers the scan.
2. **A table of words** (`network_id`, word, row id) with a btree, written with `lexical_index`: equality of text
   is leakproof, so it enters under row level security; no security change. It costs rows and writes (one per
   distinct word of each text), a backfill, and the ranking has to be written again over it.
3. **Partition `lexical_index` by network** (hash): the scan reads one partition. It rewrites the table.
4. **A `SECURITY DEFINER` function** that filters by the network of the setting and then uses the GIN, or
   marking `ts_match_vq` leakproof. Both are decisions of security: the first moves a barrier into one function,
   the second needs a superuser and lets an error message or a timing of that function see rows of others.

`btree_gin` with (`network_id`, `tsv`) only narrows to the network, as the btree does: `@@` still does not enter.

### Decision

Option 2 (PF42–PF44). No security change: the barriers between networks are the ones of before.

- `lexical_words`: a row for each different lexeme of each row of `lexical_index`, under row level security. Its
  primary key (`network_id`, `word`, `seq`) includes what the search filters by and returns, so the search is an
  index only scan; a second index (`network_id`, `seq`) serves the deletes.
- A trigger of `lexical_index` keeps it, so the release before writes it too. The words are the lexemes of `tsv`.
- The search asks for the lexemes of the words of the question with `= ANY`, groups by text and keeps the score:
  how many words of the question the text has.
- A migration writes the words of the rows from before, locking them by batches. A row whose words it cannot
  write (held by a write through every try, or too large for the index) does not stop it: with `tejente update`
  the release before is already stopped, so a failed migration leaves the instance without service. It is listed
  in `lexical_words_pending` (network and id, under row level security) and warned of in the log. The search
  reads the listed rows from `lexical_index` by their primary key, with the condition it had, so a text without
  words is still found; with an empty list it reads nothing there. The trigger takes a row out of the list when
  its words are written or removed; saving the same text again changes nothing, and the row stays listed. An
  error that is not of a row still stops the migration, and so does not getting the lock of `lexical_index`:
  both migrations ask for it a second at a time and give up after some three minutes, for example because a
  backup is reading the table. The next start tries again.

### Consequences

- In the large network of the bench the search of one question goes from 775 to 98 ms
  ([Since SPRINT-175](PERFORMANCE.md#since-sprint-175)).
- About one row for each different word of each text: for 102 000 texts of 8 to 39 words, 450 MB with its
  indexes, beside the 82 MB of `lexical_index`. A write of a text writes some 7 KB more of WAL.
- An index only scan needs the table vacuumed: after many writes it reads the table too until autovacuum passes.
- The GIN index and `tsv` stay while a release reads them; a later release removes the index.
- The entry of the index holds the network, the word, the claim id and the area id, and a btree takes 2 704
  bytes. With a word of 2 047 bytes, the longest kept, and a claim id as they are made, the write fails from an
  area id of 566 bytes with a short network id, and of 509 with one of 63 (measured). A new
  area id has at most 200 characters (AR1), which leaves the entry under its limit; an area made before
  that limit could be longer: its text is listed in `lexical_words_pending` if the fill cannot write it, and a
  later write of it that changes its words or area fails while the entry does not fit.
- A listed row costs the search a read by primary key and the match of `tsv`: cheap for a few rows.
- To go back, run the release before: it reads `lexical_index`; the tables and the trigger may stay.

## ADR-148: A tray keeps the next instant of each of its sources

- **Date:** 2026-12-29
- **Status:** Accepted by the sprint SPRINT-159; a wrong instant would hide something pending until the hourly
  check, so a person reviews it. Amends ADR-073 (applying a change)
- **Context:** A change computed again the sources that follow it and then asked every source that waits for the
  clock for its next instant, to keep the earliest. For expiring claims that read every active and suspect claim
  of the areas, for each tray, and nearly any event reaches one of those sources.

### Decision

- **One instant for each source** (PF23), in `pending_trays.next_by_source`; `due_at` stays the earliest, so
  the poll (ADR-145), `pending` and `pending_verify` read what they read. A change asks again only the sources
  that follow its type. A source that waits for the clock therefore declares in `events/0` every type after
  which its next instant may come earlier, not only those that change its items.
- **The claims by end** (PF24). The warning is one for the network, but in months it is as long as the months it
  spans: the first claim to end is not always the first to warn. Once one claim is found, the calendar says which
  later ends would warn before it (the warning depends on the date of the end and keeps its time, and none
  further than the longest warning can), and the read jumps to the next of them. The pages double from 5 up to
  500 while nothing ends the search, which is what claims the member does not see cost (PF25). The range is on the columns `valid_until` and `state`, so under
  row level security it still enters `claims_expiry`.
- **A column that cannot go stale** (PF26). The release before this one writes the tray without knowing the
  column, and it may write it with the same `verified_at`, fingerprint and `due_at` while another instant
  changed, so no comparison with the rest of the row would tell. Each write of this release changes the column
  (it carries a new id) and a trigger empties it on any update that leaves it as it was. A tray without it asks
  every source once, at its next change.

### Consequences

- Migration expand only: one nullable column and one trigger on `pending_trays`. To roll back the release,
  nothing to do: the one before ignores the column and the trigger empties it when it writes.
- A change that no event tells and that moves an instant earlier is found by the next rebuild or the hourly
  check, as for the items.
- A claim the member does not see that ends before the first one seen is still read: a member who sees none
  reads every claim not yet warned of the areas, in pages that double up to 500. With a warning in months or
  years, claims on the few later days that may warn earlier are read too, at most a page for each of those days
  when they are seen.
- Known and from before: with a warning in months, the instant of a claim not yet in the warning
  (`end - span`) can already be past, and `came_due?` ignores one that was past when the tray was computed, so
  that claim is found by the next change or the hourly check.


## ADR-149: The reads of one operation share a read only transaction

- **Date:** 2026-12-30
- **Status:** Accepted by the sprint SPRINT-164; it touches the isolation between networks, so a person reviews
  it. Builds on ADR-031 and ADR-075
- **Context:** A read outside a unit of work opens a transaction of its own to run as the app role with the
  network set: `begin`, the setting, the query, the reset and `commit`, five statements for one answer. An
  operation that reads thirty things does it thirty times.

### Decision

- **A port** (PF38). `Deps.reading(d, fn -> … end)` runs a stretch through the port `ReadGroup`; its Ecto
  adapter is `Sql.read_only/2`, the one in memory only marks the stretch. One repo (`knowledge`), one network.
- **Read only, by PostgreSQL** (PF38). The setting that opens the group also sets `transaction_read_only`, in
  the same statement and before any query: a write inside is refused by the database. A unit of work and the
  queries across networks, which would change the role or the network of the transaction, are refused by `Sql`.
- **The same isolation** (PF39). The role, the network and `transaction_read_only` are local to the
  transaction, so nothing stays in the connection, behind a pooler in transaction mode too. Policies,
  `TenantGuard` and the reset are the ones of before. A group joins the unit of work or the group of its
  network, and raises inside those of another. Inside any other transaction of the repo it opens nothing (it
  would make that one read only). A process started inside it takes its own connection and its own setting.
- **Nothing outside the server** (PF40). The adapters that call a model, a judge, an embedder, a vault, a
  webhook, the notifier or the mailer, and the doubles of the tests, first ask
  `Tejente.Shared.ReadGroup.external!/1`. In the tests it raises, naming the call. In production it only logs a
  warning: a mistake there holds a connection longer, which is no reason to fail a request that works.

### When to group and when not

Group a stretch that only reads, sends only short queries and whose errors are not caught inside it. Do not
group:

- anything that writes, also a write made on the way (asking for a tray, the usage of a question, a gap);
- a stretch with a call outside the server;
- queries of seconds each: the group holds its connection and has, as a whole, the time limit of one query
  (15 s), where each read on its own had it;
- a stretch that goes on after a read fails (a `rescue` with a fallback): the transaction is aborted and every
  read after it fails;
- `FOR UPDATE` or an advisory lock of rows to write, which a read only transaction refuses;
- reads that start processes which read;
- the repos of `networks` and `accounts`: their reads are sent bare, so a transaction would add statements.

A group is not a picture of one instant: the isolation level stays `READ COMMITTED`.

### Consequences

- Grouped: `search` (retrieval and its notices; the evidence; the rest of the answer), `pending` and the
  headline of `whoami`, `explore` `to_review` (the review queue, with the search by vectors apart),
  `list_claims`, `list_pending`, `custody list`, `work search`, `workflow case-search`, `pointer search`,
  `entity search` and `skill list`.
- Statements, in the network of 12 areas of `docs/PERFORMANCE.md`: `search` 82 to 42, `review_queue` 96 to 40,
  `pending` without a tray 243 to 63 and from its tray 146 to 34, the lists 10–71 to 6–19. Reads do not change.
- An operation that was slow in many short queries could now end at the limit of its group. The review queue
  and `pending`, the largest, were measured far under it in the large network of the bench.
- `list_pending` is grouped whole, with its search by vectors of possible answers for at most 20 items: 1.8 s in
  that network. If it grows, that search goes out of the group, as in the review queue.
- `pending` with no usable tray (one behind for too long, or sources chosen by the caller) has 15 s for all its
  reads together, where each one had them: 0.4 s in that network.
- No migration and no change of the API. To go back, revert: nothing is stored.

## ADR-150: Forms of an area and their submissions

- **Date:** 2026-12-30
- **Status:** Accepted by the sprint SPRINT-165; it decides who reads and sends, so a person reviews it. Builds on
  ADR-031, ADR-047, ADR-071 and ADR-103
- **Context:** Whoever is not of an area has no way to send it something with the same data every time.

### Decision

- **A module of `knowledge`**, `forms`, with its own tables: forms, versions, submissions and the count of each
  day. A submission is not a work.
- **No new permission.** Reading takes `knowledge.work.read`, writing `knowledge.work.write`; who prepares a
  draft writes in the area and who publishes, pauses, archives, changes visibility and limit, and handles the bag
  decides there. Both are read again with the rows locked.
- **One published form per area** is a rule of its own, checked in the use case and by a partial unique index
  over `published` and `paused`. Lifting it later moves no data.
- **Sending is open to the network.** `get` and `submit` of a published form ask for no access to the area, and
  answer only name, description, privacy text and fields (and the area when it is discoverable). `visibility`
  says who `list` gives it to and closes nothing. A form that takes nothing answers as one that does not exist.
- **What was sent is in one place**, the column `content` of its submission, written with no query log.
  Events, notices, stored results and `pending` hold ids and counts. An unexpected failure of `submit` or of a
  mark is raised again with no argument nor message of the original. Deleting and the purge of spam (30 days,
  process `form_spam`) set the column to NULL.
- **Values are JSON values**: a number is a number and yes or no a boolean, not texts; a page that reads them
  from a form converts them before.
- **No `resume` action**: it is `publish`: it puts the draft in force, when there is one, and resumes.

### Consequences

- **A submission that holds its data keeps its area from being retired** (FM75), as a document in custody does,
  so nothing somebody sent is left where nobody can read or delete it. The forms themselves do not count.
  While an area is retiring its forms take nothing, and who decides there deletes what was sent. The count is
  made under the lock of the area, and a send reads the area again under it (`area_open_now`, FM76), since a
  request loads the configuration once. The number travels as an optional field of the refusal, so events
  already stored and the release before keep working.
- The purge of an entity does not look into submissions: they are what somebody sent, not derived from the
  entity, and are removed with `submission-delete`.
- At the debug level Phoenix logs the parameters of the MCP endpoint, so `data` is one of the
  `filter_parameters`: the key, wherever it is and in any key that contains it, is written as `[FILTERED]`. A
  page that takes a submission has to send its values under such a key, or add its own.

### Known limits

- Spam in a suspended network is not purged while it is suspended, since the processes run for active networks
  only: its data is removed when the network is active again, however long after the 30 days.
- An agent with an `approve` delegation in the area decides there as anywhere else: it publishes and reads,
  processes and deletes what was sent.


## ADR-151: The web pages of forms

- **Date:** 2026-12-30
- **Status:** Accepted by the sprint SPRINT-166. Builds on ADR-071 and ADR-150
- **Context:** A member fills in a form without an agent and without seeing its area; who decides there needs a
  small page for what was sent.

### Decision

- **Two addresses.** `/n/:network/forms/:id` is the page to fill it in, made of the id alone; the management of
  a form is `/n/:network/forms?form=<id>`.
- **The page to fill in reads `Open`**, not `get`: it gives the published version and no area to everybody, also
  to who sees it, so the page cannot show what one reader has and another has not.
- **The request of the web** is `<member>:web:<form>:<page>`, the last part kept in the form so that a
  reconnection sends it once.
- **What is typed travels as `form_data`**, filtered from the logs; the state of the page keeps it in a value
  that prints none of it, the send rescues any failure and says only its name, and the button is disabled until
  the page is connected, so a plain submit never puts values in an address.
- **Every read after the page is drawn reads the member and the configuration again** (events, filters and
  other patches of the address, the opening of a submission, "send another", the notices of the network),
  since a page stays open and the configuration it opened with would let who lost a role or left go on.
- **What was sent is kept in the forms page as what is typed is**: in a value the state of the page does not
  print.
- **A form hidden from the list is still listed to who writes in its area** (FM14), and the page says so. Where
  every person writes, it is listed only to who decides there and to who created it (FM77): an area set as
  `open`, or `public` or `internal` by default.
- **Resume does not publish**: `publish` with `resume: true` is refused while a draft waits.
- **Coming back after signing in** is kept only for the addresses of forms, and only up to 500 bytes: the
  session is a cookie.

### Consequences

- Whoever asks for a form signed out and signs in later in the same browser session lands on it.
- Who signs in with a temporary password keeps the address through the change of password, and comes back to
  the form after choosing the new one.
- A number typed with what could be a thousands separator of the language of the page is refused, not guessed.
- A failure of the database while the menu or the counters of the page refresh is not rescued by the page.

## ADR-152: A submission becomes a case of the workflow of its area

- **Date:** 2026-12-30
- **Status:** Accepted by the sprint SPRINT-167. Builds on ADR-071, ADR-084, ADR-142, ADR-143 and ADR-150
- **Context:** What an area collects through a form is often the start of work with phases. Somebody had to
  read the bag and type a case, copying into it data that everybody who sees the area would then read and that
  `submission-delete` could not remove.

### Decision

- **The destination is part of the form version**: the workflow of the area, never of another. The case opens on
  the workflow active in the area when it opens, so an archived one replaced by another lets a submission that
  waited be opened.
- **The submission is stored first, on its own**; the case opens after, under the lock of the area, reading the
  submission again. A failure leaves a reason with the submission and `submission-process` tries again. The
  port `Forms.Domain.CaseOpener` keeps the forms from depending on the cases.
- **The network is the author** of the case and of its works, the id `system`. No work was authored by it
  before, so the release before was run against this data: a member reads, notes, edits, reassigns, starts and
  closes such a work, and its case is read and cancelled. Its one difference is that closing it queues a notice
  to `system`, which is delivered and marked as the rest: nobody receives it and nothing is retried. Whoever
  sent gets no right and no notice. The handoff of the first work spends nobody's limit.
- **Nothing is copied.** What is shown beside the case and its works, and sent in the notices of external
  systems, is read from the submission each time.
- **A notice carries the values as they were sent** (FM51), e-mail addresses included: they are what the system
  has to work with. The labels, names, notes and the rest lose them (XN7). The composer of submissions marks
  each value with a struct (`NoticeBody.Submitted`), which no text nor key written by a member can pass for.
- **One place says who reads it** (`Forms.Application.Beside`): who decides in the area, and whoever has an
  open work of a phase of that case. It is narrower than seeing the area, and ends with the work.
- **`case-start` is refused** where a published form with that destination takes the cases, so there is one way
  in and every case of the workflow has its data in a submission.
- **Spam cancels only untouched cases**: no note, claim, attachment nor change by a member.

### Consequences

- A submission whose case cannot be opened cannot be marked as done by hand: it is opened, marked as spam or
  deleted.
- **Known limit: the responsible is not always told.** A stop or a failure between storing the case and its
  handoff leaves them untold: it is logged, and sent only when the same `requestId` of the submission is sent
  again, as with `case-start`. No sweep recovers lost handoffs. The work is still in their pending list.
- What an external system received cannot be deleted there, e-mail addresses included; `publish` and `update`
  of the form warn of it.
- The open links of a later sprint open cases by the same path, with no member who sends: the name of the case
  takes no value from them.

## ADR-153: Open links of a form

- **Date:** 2026-12-30
- **Status:** Accepted by the sprint SPRINT-168. Builds on ADR-104, ADR-150, ADR-151 and ADR-152
- **Context:** Who is not in the network has to be able to send a form. It is the only part of the forms open
  to people with no account.

### Decision

- **A link is a random token** of 32 bytes, of one form, of which only the SHA-256 is stored. It travels after
  `#` as `/f#<network>.<token>` and is posted in the body (the pattern of ADR-104). It is told once: the result
  kept for a repeated `requestId` holds no token.
- **It is no actor.** `SubmitByLink` takes no member and grants nothing: it writes one submission in the form
  of the link. No other use case accepts it. A stored
  event keeps the id of the link as its actor, and as `link_id` in its data; no kind is stored.
- **One dead answer.** Whatever is wrong with a link, the answer is the same bytes and comes no sooner than a
  floor (250 ms). The token is hashed and looked up first (`KnownLink`, FM79): for one that is nobody's,
  nothing else of the network is read.
- **The limit that holds is by link and UTC day, in the database**, under the lock of the area. It is a count
  apart from the one of the members. The limit of 10 by address and hour is kept in memory, by link and
  address, since `x-forwarded-for` can be written by a client.
- **The body is read before the parsers** (`OpenFormBody`), with its own size limit, and kept behind a
  function in the connection: never among the parameters, so no log nor error page holds it.
- **The request id is of the link**, hashed; with other data the request is refused and no reference is told.
- **The origin is said, not the person**: "received by an open form, not identified", to whoever sees the
  submission, its case or its work. The name of the link goes only to who may read the submission, since a
  name may say who the link was given to (FM71).

### Consequences

- Who has the link can fill its day and leave the rest out until it is revoked or another is made.
- The daily limit of a living link can be changed (FM78). The counts of the day and what was already told stay,
  so each notice goes at most once a day; lowering the limit under what came in makes the link full without a
  notice.
- The name of a link goes to external systems with the submission, so it should not name a person.
- The default privacy text says what is kept of who sends (a session cookie, and the hashed address for up to
  an hour, FM80) and that other systems may get what is sent. The hash of an address is not anonymous.
- The default privacy text is not legal advice.
- Migration `20270127100000_create_form_links`: expand only (`form_links`, `form_link_days`,
  `form_submissions.link_id`).

## ADR-154: Nightly backups are encrypted to a public key and sent by the server

- **Date:** 2026-12-30
- **Status:** Accepted (by the sprint SPRINT-169). Extends ADR-110, which left scheduling, rotation and external
  destinations out.
- **Context:** A backup holds the keys that open everything, so it cannot leave the server as it is, and a server
  that has been entered must not give back the copies already sent. `.env` reaches the application container whole.

### Decision

- **It belongs to `tejente`,** not to a fleet, so that one installation has it too.
- **`age` with a public key only** on the server. The private key is made and kept elsewhere.
- **`rclone` to any S3 store.** Credentials reach it by its environment; nothing is an argument.
- **Both programs are downloaded at a fixed version** and checked against a checksum of the archive and another of
  the program, the latter before every use. rclone publishes the checksums of its archives; age publishes none.
- **`/opt/tejente/backup.conf`,** mode 600, read as `.env` is, outside `.env` and outside the backup.
- **A systemd timer** written by the command. A server without systemd gets no schedule, only the advice.
- **The minutes are chosen once,** when only an hour is given, and written in the timer. A night the server was off
  is not made up at boot, which would stop the application at any hour.
- **The nightly files have their own directory,** unencrypted as the others, so that `tejente restore` takes them
  and removing the old ones never reaches a backup made by hand or by `update`. The last 3 are kept.
- **Nothing is removed from the store:** expiry is a rule of the bucket, and the credential may be one that cannot
  delete. The size is checked when it can read; when it cannot, the status says it was not checked.
- **The application runs again before the encryption and the uploads,** which hold no lock of the commands. A run
  waits up to an hour for an update or a restore.
- **The notice is two requests,** to the address and to the address with `/fail`.
- **A run is good only if the application runs again.** When it does not, the file is still encrypted and sent, the
  run is failed and the address is requested with `/fail`.
- **A restore that did not end is written down** (`/opt/tejente/restore.unfinished`), so that the nights do not take
  an empty or partial database as good and remove the good copies. Until a restore ends, `backup-run` fails,
  `update` refuses and `backup` warns. Removing the file by hand is for whoever knows the data is good.
- **A backup that stops the application writes it down** (`/opt/tejente/backup.stopped`). The next night starts an
  application that a killed run left stopped; `tejente stop` removes the file, so one stopped by hand stays so.
- **The test with a real systemd runs in CI only.** A privileged container whose first process is systemd is not
  isolated from its host: on a person's computer it started getty on the consoles of the machine, closed the desktop
  session and changed `kernel.sysrq` and `kernel.core_pattern`. `deploy/e2e_server.sh` refuses it outside GitHub
  Actions before creating anything, and its image masks the units that reach the consoles, the hardware and the
  kernel. Elsewhere `recovery_e2e.sh` uses the server without systemd, calls `backup-run` itself and says that the
  timer is not tested.

### Consequences

- The application stops for a moment each night, and a backup needs about twice its size free besides the 3 kept.
- The server needs `unzip` or `python3` to unpack rclone.
- Restoring from the store is by hand: download, `age -d`, `tejente restore`.
- With the vault on S3 the bucket is not copied, as in ADR-110.
- Only SeaweedFS is tested among the stores.
- A run killed with SIGKILL or by a power cut tells nobody: it writes no status and requests no address. A watcher
  of the address sees that the request did not come.
- A file of `nightly/` dated in the future (a clock that was wrong) keeps one of the 3 places until that date passes
  or it is removed by hand.
- An application that was in a crash loop before the backup counts as started when Docker takes the order.

## ADR-155: tejente-fleet is published with each release, and tested for real by hand

- **Date:** 2026-12-30
- **Status:** Accepted (scope decided by Ricardo, 2026-12-29 and 2026-12-30)
- **Context:** `tejente-fleet` is for others to create instances. It has to be downloaded without the repository,
  and it spends money of who runs it. There is no Mac to try it on, and pull requests to `dev` must not get longer.

### Decision

- **One package per release**, `tejente-fleet-<version>.tar.gz`, with the command, the modules and the release files
  it installs, so that a command creates instances of its own release. `install-fleet.sh`, pinned to the release,
  installs it for one user. Its line in `SHA256SUMS` shows integrity, not origin.
- **Linux and WSL.** On macOS it warns that it was not tried there.
- **Heavy checks only towards `main`:** the jobs `fleet` and `fleet-macos`. `fleet_test.sh` runs in a job
  of its own, `fleet-test`, beside the others, in the pull requests that change `deploy/`, the guide or the workflow
  (`scripts/ci_changes.sh`), so that the rest do not get longer.
- **The test with a real droplet is by hand**, before a release that changes `deploy/fleet/`, and its report goes in
  the pull request of the release. It is never in CI: it would need a token that spends money in a public
  repository.

### Consequences

- The format of the fleet folder and the commands are public from here: a change has to read what is there.
- `fleet-macos` is seen for the first time in the pull request of a release.

## ADR-156: The package of a network, and where it lives

- **Date:** 2027-01-01
- **Status:** Accepted (scope decided by Ricardo, 2027-01-01)
- **Context:** A network has to leave one instance and enter another. `network.json` carries areas and members,
  no content. The two schemas of a network belong to two contexts that may not depend on each other, and the
  format is of neither. The file is read on a server from whoever hands it over.

### Decision

- **The format is in the kernel** (`Tejente.Shared.NetworkPackage`): the only code every context may use. It
  knows no table and no context; it uses Elixir, `:zlib`, `:crypto` and files. A new app for it was not made:
  it would add a build and image step for a few modules.
- **Each context declares its tables** (`<ctx>/shared/infrastructure/package_tables.ex`, beside
  `TenantGuard`), as data of the kernel's `Table`. A test of each context compares it with the database.
  Who composes an export passes the collections of both to the writer and the reader.
- **A zip written by the project, not `:zip`.** The tests run on OTP 27.0.1, whose `:zip` has no Zip64, and
  `:zip` was not known to keep an entry out of memory on any version. The writer deflates lines and stores
  files, states every size with Zip64 and patches the local header instead of using data descriptors.
- **The reader takes only what the writer writes:** no comment, no data descriptor, no extra field but Zip64,
  no gap between entries. A package unzipped and zipped again by another tool is refused.
- **JSON is measured before it is decoded.** Decoding takes many times the memory of the text (a 260 KB zip
  reached 2.4 GB) and raises on a huge integer. One pass that keeps three counts refuses depth, number of values
  and length of numbers; the decoder's failures, raised or returned, are refusals. The values of the manifest are
  also bounded by the number of entries of the zip. Measured peaks: refusing a hostile line or manifest, under
  65 MB; the most complex line taken, 60 MB; the manifest of 200,000 entries, about 530 MB.
- **The writer guarantees the reader takes it:** an entry that would expand too much is stored, with a floor of
  `total floor / max entries`, so that what stays below it never adds up to more than the whole may expand.
- **JSON lines,** one file per table (`knowledge.claims`, `networks.roles`), so that nothing is loaded whole.
- **Ids are kept.** Numbers of a sequence shared by the instance do not travel: lines go in their order.
- **The address of an external system travels readable;** its signing secret does not (Ricardo).
- **Left out beyond secrets** (to be corrected in review): usage and questions, open form links, MCP event
  webhooks, whether the network is suspended, when each member joined and the wake preference, and the AI
  settings, limits, vault prefix and key reference of the settings.

### Consequences

- The package is not encrypted: it holds the content of the network and the e-mails of its members (SPRINT-183
  adds the password).
- A piece of a `jsonb` column that must not travel has to be declared by path: the tests see a new column, not
  a new field inside a document.
- What the destination has to do: compute vectors and indexes, number sequences, give each external system a
  new signing secret, point each document version at its own vault, and find members by e-mail.
- The largest legitimate rows are an import of 25 MB of text in segments and long histories, tens of thousands
  of values. A row beyond a limit stops the export with its reason.
- The package is created with mode 600. It is empty and has the mode of the umask for an instant before that:
  Erlang cannot create it with the mode.
- `reduce_collection` and `reduce_file` check size and hash at the end of an entry: an import verifies the
  package first, or undoes what it did when they refuse.

## ADR-157: the export of a whole network is prepared in background and kept sealed in the vault (SPRINT-180)

Status: accepted. Date: 2027-01-01.

### Context

ADR-156 fixed the package. An administrator of a network needs to ask for the one of the whole network, which may
take long, and download it later. TN6 gave "export" to the instance admin only.

### Decision

- **Who.** The administrator of the network by membership, signed in on the web, read again on each call
  (`Administrators` port, as external systems). Not the instance account: it does not read content (TN6).
- **A module `exports` of `knowledge`,** which holds most of the rows and all the files, with a tenant table
  `network_exports` (no content). What is of `networks` and `accounts` comes through a port the web composes
  (`NetworkSource`): contexts do not call each other.
- **A process of its own,** not the scheduler: a suspended network takes an export, and one may outlast a tick.
  A lease on the clock of the database, renewed by a heartbeat process; three attempts. The read of the database
  waits for a turn of `Scheduler.Gate` (TN14), the copy of files does not hold one.
- **One snapshot.** `knowledge` is read in one `REPEATABLE READ, READ ONLY` transaction through cursors, with the
  network in every query and Row Level Security. Under `READ COMMITTED` a test shows a document written meanwhile
  in the package; under `REPEATABLE READ` it is not. It lasts at most ten minutes.
- **Order of reads across contexts.** There is no transaction over two contexts. `networks` is read (one snapshot
  of its own), then the snapshot of `knowledge`, then `networks` again, and the second read of `networks` goes in
  the package. What `knowledge` rows point at there (the network, its settings and areas, the roles and what they
  give, the visibility of areas) must be equal in both reads; otherwise the rows are read again, three times at
  most. Histories only grow between the two. Members do not: removing one deletes its membership row and, in the same
  transaction, reserves its actor id in `reserved_actors`, which travels. So what `knowledge` rows say of a member
  removed meanwhile resolves to a reserved actor, with no membership and no e-mail in the package.
- **Files after the rows,** outside any transaction. References are the `vault_ref` and `vault` fields of stored
  objects and the streams of files kept with no document. A file that is gone and that only a retired document had
  (`retired`), or that nothing holds (`not_kept`: an older state of a claim), is listed as missing; one that
  something holds fails the export. The name and media type of a file kept with no document are only in the
  vault, so `knowledge.files` carries those of every file.
- **The address of an external system** is opened from `confirmed_sealed` and travels as `address`; the signing
  secret stays, and so does the draft.
- **Kept in the vault,** so it is sealed with the key of the network, is there from every server with S3 and goes
  with the network (TN10) with no code of its own. Behind 32 random bytes: the vault keeps one object per content,
  and without them a deposit of the downloaded zip would be the same object, destroyed with the export. The row
  notes each content before the vault is asked to keep it, so none is orphaned.
  Only the holder of the lease drops the contents a row names; a server that lost it touches none of them, and
  shreds what it stored itself when it learns so.
- **Download** at `/n/:network/exports/:id/download`, a browser session route: no token to guess or reuse.
- **The admin log** gets `export.requested`, `export.downloaded` and `export.removed` by an event
  (`knowledge.network_export.acted.v1`), published in the transaction of the change.

### Consequences

- The plain package is on the disk of the server while it is made (folder 700, files 600), and needs room for it
  there and again in the vault. What a killed server leaves is swept after fifteen minutes without activity.
- A snapshot holds back vacuum while it lasts.
- **What is purged or retired later stays in an export.** A ready export, or one being prepared, keeps until it
  is removed or expires (7 days) the text of an entity purged and the content of documents retired after its
  snapshot. Backups already do the same, and the purge of an entity (EN21) does not touch the vault. Whoever needs
  it gone removes the export. Confidence: medium. It changes if a legal demand needs an erasure to reach exports
  at once.
- A download is logged when it is granted, whether or not it ends: not a HEAD, nor one refused for want of a turn
  or because the file cannot be opened.
- A new ready export removes the one before. On the disk vault a download already running ends, as the file stays
  open; on S3 it is cut once the cleaner removes the object, within `TEJENTE_JOBS_INTERVAL`, and is asked again.
- A node with `TEJENTE_JOBS_INTERVAL=0` refuses to take a request, even when another node of the same database
  would prepare it.
- There is no limit on how often one is asked; each new one mails the other administrators.
- A server that stalls past its lease while the export is removed, and then dies after storing and before saying
  so, leaves that one content in the vault until the network is deleted.
- A member removed and an area changed at once may make the rows be read again.
- Rolling back the migration drops the table; sealed files it named stay until their network is deleted.

## ADR-158: a network is imported as a new one that does not exist until it is whole (SPRINT-181)

Status: accepted. Date: 2027-01-01.

### Context

ADR-156 fixed the package and ADR-157 the export. The instance account must be able to bring one in. The package
is written by somebody else, and files cannot be stored in the transaction of the rows.

### Decision

- **Who.** The permission `networks.network.import`, of `instance_admin` only, for a person signed in.
- **A state, not one transaction.** `knowledge.network_status` records the import before any content. In
  `networks` the row of the network only reserves the id (status `deleted` plus `importing_job`, so the previous
  release takes it for a tombstone); every other row of `networks` is written in the activating transaction.
- **One server at a time,** under a lease on the job, renewed by a heartbeat. Each claim raises an epoch, and
  every write of `knowledge` rows checks it: a server that comes back writes and removes nothing. A server that
  died is not resumed: what it wrote is purged and the import fails, to be asked again. Every step of `networks`
  also requires the job to be in the state the server left it, so a cancel accepted while the package is read
  ends the import.
- **It opens once.** With the row of the status locked, the rows of `knowledge` are counted against the manifest
  and every file looked for in the vault; only then is the network activated and opened, by a conditional update.
  From there nothing opens it again: a suspension holds, and a deletion ends the import as failed.
- **A purge** removes the rows with the fence locked, then the vault with no transaction open (a large one takes
  long) while the row of the status keeps the id, and frees the id last. A new holder repeats what is missing.
  One purge of an id runs at a time, under a Postgres advisory lock of its session: a holder that has just lost
  its lease ends removing before another frees the id, so it never removes the files of a later import.
- **A lease is kept through trouble.** A renewal that fails (the database away, or the row of the job held by
  the activation itself) is tried again at the next beat; only `:lost` stops the heartbeat.
- **A value is refused only when code would act on it:** turn it into an atom, a struct or a permission, or
  fail on it. What a history says was done (`role_history.action`, `role_assignment_history.action`,
  `admin_log.event`) and what a caller chose to name something (`request_id`, `source_id`, `external_id`, the
  id an external system gives a work note) is text, with whatever characters.
- **The package is hostile.** Besides NP6 and NP10-NP13, every stored document is walked before `Codec` sees it:
  closed lists of structs per column, atoms the code itself writes, closed values for states, bounded depth,
  numbers and dates; the kind of every field and list element, nested structs included. Columns come from the
  static declarations, and every text column that travels is in a closed list or declared free text
  (`Columns` in `knowledge`, `ImportCheck` in `networks`), which a test compares with the database. The
  documents of the logs of `networks` must be objects. A test imports a network built through the use cases with
  something in every travelling collection, from and to disk and S3 (NI5, NI15), so that what a real network
  holds is not refused.
- **Bounded.** `knowledge` rows are read 200 at a time and of a file only its hash is kept. The rows of
  `networks` are held together: at most 200 000 and 128 MiB.
- **Rows** go in by `jsonb_populate_recordset`, in the order of the package, numbered again. Nothing goes through
  the use cases, so nothing is emitted.
- **Upload** in parts of 8 MiB, sealed in the vault under a scope of no network, dropped when the import ends and,
  if never finished, after a day. The limit is `TEJENTE_IMPORT_MAX_MB` (5120).
- **Members wait** in `networks.awaiting_members`. They are actors of the network with no account: LoadNetworkConfig
  marks them `awaiting` and nothing is sent to them. Accepting an invitation for their actor id takes their name
  and the end and reason of their roles. Nobody else can be given that actor id or that name, and their e-mail
  is not invited under another actor id. Who joins and finds their name taken joins without it. A package of a
  network that already holds both, which its lines tell apart (`waiting`), is taken with the one who joined
  keeping the e-mail and the name, and who waits their actor id.
- **One form rule.** The e-mail, actor id and role id of a member are `Identity`, and the name of a network
  `Network.name/1`, for the writers and for the import: no network holds a value it cannot be imported with.
  An actor id and a role id are at most 300 bytes, what a package carries (`Lines`). An unanswered yes or no of a
  document whose struct starts it as `false` is written as `false`.
- **The administrator** is invited as the instance (AUTH22). With mail the instance account never sees the link.
- **External systems** get a new secret and wait (`waits_confirmation`). A phase may be theirs meanwhile; the
  store queues nothing without a confirmed address, and the test that confirms queues the open phases.

### What is not restored

Accounts, sessions and API keys; invitations; links of forms (a submission keeps the id of its link, which no
longer exists); webhook subscriptions of agents; the AI key, the mail, model settings and limits of the
network; signing secrets, PINs and tests of external systems; leases and works held by agents or systems; the
status and the last change date of the network (a suspended one comes in active: only the instance account
imports, and it can suspend it again); sequence numbers. Imports of
documents pending or running arrive failed. Vectors, indexed words, pending trays and the storage count are
rebuilt. The instance adds to the admin log what it does.

### Consequences

- A member an administrator named `system`, `system:…` or `instance-admin` exports and is refused on import:
  the writers take those actor ids (AUTH22) and a package somebody else wrote may not bring them (NI4).
- The rows of `networks` are written in one transaction, from memory, with a limit of 200 000 rows and 128 MiB.
  The export has no such limit: a network with more administration rows, most likely of its admin log, exports
  and cannot be imported.
- **Do not import during an update.** The window of the previous release is the whole import. It takes the
  reserved row of `networks` for a deleted network whenever it boots. A trigger on `knowledge.network_status`
  keeps the row of an import it would mark `deleted`, so it purges nothing and the import goes on (the release
  after it clears `importing_job` when it records a delete, which the trigger lets through). Two cases are not
  closed, as the two contexts commit apart and the earlier release cannot be changed:
  - it boots between the two reservations of the id (`networks`, then `knowledge`): it writes the row of
    `knowledge` first, the import fails and that id cannot be used again;
  - it read the reserved row at any time of the import and writes after the activation: `networks` says active,
    `knowledge` says deleted, and the rows are kept. Nothing puts it right by itself: it is recovered only by
    hand, setting `knowledge.network_status.status` of that network to `active`.
- A holder that stalls inside a purge, with its connection still alive, keeps the other servers from ending
  that purge until it goes on or its connection drops.
- Not checked as references, as a real network may hold them dangling and nothing resolves them into access: the
  anchor of a handoff, a link of a work to a gap, the proposal of a gap (a claim or a pointer, and a claim may
  have been purged with its entity since), the canonical gap of a duplicate, the claim a claim was merged into,
  the recipients a document is shared with, and the authors of events, notes and histories.
- A server that stalls past its lease while storing a file, and stores it after the purge, leaves that file
  unreferenced until a network of that id is deleted.
- A server that is alive but stuck keeps its import, as its heartbeat goes on.
- An indexing given up after five attempts leaves `search` and `whoami` saying `failed`; the instance account can
  have it tried again (`NetworkImports.reindex/2`), also for one left without meaning for lack of a model.
- The address of an external system is checked for its form on arrival, and for where it leads when something is
  sent to it, as any address.
- Skills and workflows of a package are instructions for agents: it must come from somebody trusted.
- Rolling back the migrations drops the jobs and the members who wait; it is done by not importing.

*Added by SPRINT-183:* of a protected package, only the account that began the upload unlocks and hands it over
(ADR-160). The rest of this decision holds for plain packages and for cancelling.

## ADR-159: who waits after an import is invited by an administrator, and the package is sent by its own doors (SPRINT-182)

Status: accepted. Date: 2027-01-01.

### Context

ADR-158 leaves the members of an imported network waiting, with no screen. A package can put any e-mail, role or
administrator flag on them, and it can be too large for the memory of a browser.

### Decision

- **Only an administrator of the network** reads who waits and acts on them, by membership, read on each call.
  The instance account sees nothing of them.
- **Their own path** (`InviteAwaiting`), with their actor id, which `CreateInvitation` keeps refusing. AUTH21 is
  asked when inviting and again when accepting. The `admin` flag and the roles that came in the package are shown
  before inviting, and inviting who would administer asks to confirm. A role that ended is not given back; one
  the network no longer has is left out and said.
- **One at a time in a network** (an advisory lock), so that somebody with an open invitation gets no other. «Invite
  all» is one transaction for each person: a refusal or the limit of a day leaves what was made.
- **Correcting an e-mail revokes** the invitation sent to the old one. **Discarding** reserves the actor id, as of
  a member who left, and publishes `networks.member.removed.v1`.
- **The signing secret of an imported external system is made when its administrator asks for it**, and shown once
  (XS3): the one the import made was shown to nobody.
- **The package is sent to a controller** (`/admin/networks/imports`), with the session of the browser and its
  CSRF token, not through the LiveView: the page slices the file in parts of 8 MiB and asks which arrived. The
  account is read on each request.
- **The script's requests have their own pipeline** (`:browser_json`): they accept JSON and keep the session,
  the CSRF token, the actor, the language and the security headers of the browser.
- **The e-mail the administrator saw travels with the invitation**: AUTH21 is asked of the account of that
  address, so one corrected meanwhile refuses.
- **Locks are taken in one order**, the account and then those who wait, by inviting and accepting; correcting
  and discarding take the second.
- **A refusal of a package is shown as a code and a path of the format**: names, identifiers and values come from
  the package and are not for the instance account.
- **A network being imported keeps its changes waiting**: nothing loads its configuration before it opens.

### Consequences

An import that fails drops its upload (ADR-158): an address already taken means sending the file again. An
invitation whose role is archived before it is accepted is refused, and the administrator revokes it and invites
again.


## ADR-160: an export may take a password, applied when it is prepared, and the file is sealed by the project (SPRINT-183)

Status: accepted. Date: 2027-01-01.

### Context

The package is a plain zip with everything in a network (ADR-156). Whoever asks may want it protected. `:zip` does
not encrypt and the image has no program for it.

### Decision

- **Optional.** The plain zip stays the default (Ricardo). A password is 12 to 256 characters, at most 1024 bytes,
  in NFC, typed twice.
- **Applied when the export is prepared, not when it is downloaded.** The password is sent once, in the body of
  the request; the download stays a plain `GET` with nothing secret; the vault holds the protected file, so what is
  stored is already protected. Applying it on downloading would ask for it each time and encrypt while streaming.
- **A file of its own,** extension `.tejente`. All numbers big-endian:

  | Offset | Bytes | What |
  |---|---|---|
  | 0 | 4 | `TJNP` |
  | 4 | 1 | version of this layout, 1 |
  | 5 | 1 | derivation: 1 is PBKDF2-HMAC-SHA256 |
  | 6 | 4 | iterations |
  | 10 | 16 | salt of the password |
  | 26 | 16 | salt of the file, new each time it is written |
  | 42 | 4 | size of a block of clear text, 1048576 |
  | 46 | 32 | check of the password |
  | 78 | | blocks: ciphertext (at most one block) and a tag of 16 bytes |

  `master = PBKDF2(password, salt, iterations, 32)`. `check = HMAC(master, "tejente-protected-package:check:v1")`.
  The file key is `HMAC(master, "tejente-protected-package:file:v1" || file salt)`. The blocks are those of
  `BlockFile` (ADR-092): AES-256-GCM, the nonce four zero bytes and the index of the block in 8, and as
  authenticated data the whole header, the index and whether it is the last. So a block moved, repeated, dropped or
  appended, a file cut and a header changed do not open.
- **Cost.** 600,000 iterations, the figure of today's recommendations for PBKDF2-HMAC-SHA256; 42 ms on the
  development machine (Apple silicon; 1,000,000 took 70 ms). Before deriving, an import takes only 600,000 to
  5,000,000 (352 ms): more would be a way to keep the server busy, less a downgrade.
- **The password is not kept.** What waits for the background job is the master key, sealed with AES-GCM under a key
  of the instance (from `event_secret_key`) and bound to that export or import. It is removed when the job ends,
  fails or is cancelled, and with the row. The column is redacted in `inspect` and written with `log: false`.
- **Importing** reads the first bytes, in the browser before sending anything and again on the server. The password
  is asked at once and tried when the first part is there, so a wrong one costs no second upload. Tries are counted
  in the row before each one; after 10 the file is removed and the import fails, also when the server that
  counted the last one died (the next try ends it). The script never sends a password again by itself: an
  unanswered try is shown, and the person presses again; once opened, asking again costs nothing.
- **Of whoever began it.** A protected upload is opened and handed over only by the account that started it
  (`requested_by`), checked in the use cases with the row locked: otherwise another instance account could take
  an opened upload under its own e-mail without knowing the password. A plain package keeps the rule of
  ADR-158, and cancelling either stays open to any instance account. The protected file is opened into
  the swept workspace and from there it is a package as any other.

### Consequences

- Nobody can recover a password.
- A wrong password and a changed byte in the salt, cost or check of the header cannot be told apart: both are
  said as a password that does not open the file. Anything changed in the blocks, and a file cut, are said as
  damaged.
- The check lets whoever has the file try passwords without opening any block; so would the first block. The
  defence is the password and the cost.
- An instance whose `event_secret_key` changes while a job waits cannot open the sealed key: the job fails.
- An export asked where the background jobs never run keeps its sealed key until it is removed.
- While a protected export is prepared, the plain zip is in the workspace (mode 600) until the sealed one is
  written, and the disk holds both.
- One additive column in each of `knowledge.network_exports` and `networks.network_imports`. Rolling them back
  loses only the passwords of jobs in progress.

## ADR-161: a release takes the formats of the last two years, through converters, with an example of each (SPRINT-183)

Status: accepted. Date: 2027-01-01.

### Context

A package exported today must be imported later. Nothing proves it unless a file of each format is kept and imported.

### Decision

- **Two years** (Ricardo) means: a release takes the present format and every earlier one that a release of the
  last two years wrote. `Formats.history/0` says, of each format, when a release first wrote a later one; two
  years after that date its converter and example may be removed. A test fails if one is missing before.
- **A converter takes a package of one format to the next** (`Converter`), pure: which collections the earlier one
  had, which make each of the next, and what a line becomes. `Formats.upgrade/5` applies them in turn and writes
  each result with `Writer`, in the workspace, and reads it back with `Reader` and its limits. Then it is checked
  as any package (NI3, NI4). A line a converter makes keeps the limits of a line; one that fails refuses the
  package. There is none today: format 1 is the only one. The chain is proved with an invented format 0 that
  lives only in the tests.
- **One example per format, not per release** (`test/fixtures/network_packages/format-N`): the source as text, the
  zip packed from it, what it must hold once imported and which tables and columns travelled. The tests of CI
  import all of them; there is no new job.
- **The shape is pinned.** A test compares the tables and columns both contexts declare with those of the example
  of the present format; a change fails until the format is raised. `/release` checks that an example a release
  has written was not edited.

### Consequences

- The shape does not see inside a `jsonb` column: a change of what is stored there is seen only if the example has
  it and its import changes. Whoever changes a stored document decides whether it is a new format.
- The example is made from the invented network of the tests. It has what that network has: a kind of row added
  later is not in it until the next format.
- Converting takes room in the workspace for one more package.

## ADR-162: the network skill looks for the criterion before acting, as an instruction and not a lock (SPRINT-184)

Status: accepted. Date: 2027-01-02. Builds on ADR-084 and ADR-086.

### Context

The network returns a criterion when asked, but nothing made an agent ask before acting: core 6 said to search
before answering, and its description, which is what makes a client load the skill, named no action.

### Decision

- **Core 7 adds "Before you act"**: before an action with consequences the agent looks for what governs it, reads
  every result and acts on what it found. The text gives the method and no criterion, amount, role or example:
  those come only from the network.
- **What needs the approval of somebody else, or is forbidden, is not executed by the agent**, even if its person
  insists: it prepares it, sends a `handoff` about the claim without asking first and tells its person, who may
  do it. With any other rule it shows the conflict and its person decides (Ricardo).
- **An approval is the approver's own reply to that handoff**, for what was shown in it. An acknowledgement,
  silence, an expired handoff or "they told me yes" are not. If the person is the approver, their yes in the
  chat is enough (Ricardo).
- **No criterion and no way back:** a gap and the person's yes; if they already ordered that very action, the agent
  says that there is no criterion and goes on. Working alone, it leaves the action prepared (Ricardo).
- **Of two criteria in conflict, the stricter**; an expired or disputed one still counts until its owner decides.
  An action is not split, renamed or passed on to get round a criterion, and a criterion is not changed to clear
  the way for the action at hand.
- **Corrected after the runs with a real agent** (approved by Ricardo, 2027-01-02): none of the
  four lookups replaces another, because agents stopped at the first criterion they found: the criterion and the
  workflow once per kind of action and session, the entity and the works for each action; an expired criterion counts in a conflict too; what is forbidden has its own row, with the `handoff` sent and not
  offered; and the agent of who approves never answers yes without its person's yes.
- **The core is `important`**, the first one that is: who declined the skill declined a text that did not ask for
  this, so it is offered again once (ADR-086). Installing it still needs the person's yes.
- **The description lists the actions in parentheses, not after a colon** as the text of the sprint did: a colon
  followed by a space cannot be in a plain YAML value, PyYAML and Psych refuse the frontmatter, and a client may
  not load the skill. Only the punctuation changes; a test refuses it in any rendered value.
- **The `instructions` of the server say it in short**, because an agent without the skill reads nothing else.

### Consequences

- **It is an instruction, not a lock.** Tejente does not see the e-mail an agent sends nor what it does with other
  tools, so it blocks nothing: a model may skip the pause. Permissions and the approval of a phase are still
  enforced by the server as before.
- Agents search more and report more gaps: the text asks for one question per kind of action and session, in
  general words, because the question is kept and others read it.
- Every session that loads the skill carries a longer text.
- No migration, tool, permission or event. Going back is retiring the version, which offers the previous one;
  ADR-084 does not publish a retired core again.

## ADR-163: `entity search` warns of the works in progress about the name (SPRINT-185)

Status: accepted, on by default. Date: 2027-01-02. Builds on ADR-060, ADR-071, ADR-079 and ADR-162.

### Context

With core 7 of the skill a real agent still repeated an order another member had in progress: it searched the name
with `entity search`, found no entity and ordered, without running `work search`. More text did not change it.

### Decision

- **The server says it where the agent already looks.** `entity search` adds `worksInProgress`, apart from the
  entities, as `open_work` is apart from the results of `search` (WK10). It blocks nothing.
- **Few and literal matches**: in progress, by the title, every word searched, whole and folded as the names of the
  entities. No meaning, no description: a notice that is often wrong is soon ignored.
- **The sentence is fixed text** and the title travels in its own field, as data: who writes a title cannot write
  an instruction of the server.
- **The switch is one setting of the instance**, off while it was measured and on by default since (Ricardo, 2027-01-02). It is in the configuration of the deps, which the
  edge builds per call, and the edge adds whether the key reads works and which key it is.
- **The description of the tool does not name the field**, so that with the switch off nothing changes for anybody.

Taken in the sprint:

- **The key that claimed the work gets no notice, also once its lease is over.** A claim that lapsed holds nothing
  (ADR-079), but that key is not "somebody else". Another key of the same person is another agent, and gets it.
- **No notice about a work only of the person who asks** (Ricardo, 2027-01-02): started by them on the web it has no
  claim, and their agent was told that somebody was already on it. If another agent of theirs holds it now, or it is
  shared with somebody else, the notice comes.
- **With a lapsed lease the others still get the notice**: the work stays `in_progress`. `heldBy` then names the
  assignees, never the claim that lapsed.
- **Three letters, not characters**: "3M" or "2027" alone match nothing.
- **The filters `area` and `type` pick entities only**: the work may be in another area the actor sees.

### Measurement

- **The sample is small: 5 runs with the notice and 5 without it**, one model (`claude-sonnet-5`) and one case. With it 5 of 5 did not
  repeat the work, without it 2 of 5: the criterion (3 more) is met **exactly at the limit**. The 5 harmless requests were done.
- The names are at the limit too: of 20 that had to come out 2 are missing (most 2), and of 20 that had not, 1 comes out (most 1).
- **If in real use it turns out to be noise, it is switched off** (Ricardo): `TEJENTE_ENTITY_WORK_NOTICE=false` and a restart, no new
  release. Noise is notices about something else, or agents that stop or ask because of one.

### Consequences

- Names are missed when the words searched are more than those of the title ("Talleres Goñi S.L.", a second
  surname), when they are misspelt or when they are very short; a common word that is also a name gives a notice about something else.
- With the switch on, one more read of the rows in progress, and another when some match: about 10 ms with 1,000 works in
  progress. With it off, nothing.
- No migration, permission, tool or event. Going back is switching it off.

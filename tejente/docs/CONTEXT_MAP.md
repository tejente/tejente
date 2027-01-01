# Context map — Tejente

Maintained with the `elixir-hexagonal-ddd` planner (`references/10-planning.md`).
Update it in the same change as any new context, module, event or subscription.
Approved plan: `../docs/plans/2026-12-11-elixir-migration.md` (repo root).

## Contexts
| Context | Purpose | Modules → aggregates | Owns data |
|---|---|---|---|
| `knowledge` | The Tejente network of one tenant: claims, their graph, disputes, gaps, subscriptions, imports, search and exploration | `shared` (Context, UnitOfWork, value objects, AreaTree, TtlPolicy, notices, AskLlm, prompts, `Permissions`) · `claims` → Claim · `graph` → Edge · `disputes` → Dispute · `gaps` → Gap · `subscriptions` → Subscription (subscribe, list_areas, list_subscriptions) · `ingest` → ImportJob · `documents` → Document (custody: deposit, list, get, share, retire) · `handoffs` → Handoff (send, inbox, reply, ack, expiry) · `work` → Work, WorkNote (create, get, search, update, close; request 17; note, note-remove: SPRINT-138, ADR-133; Dependency: a work waits for others, told by the process `work_dependencies`: SPRINT-144, ADR-137) · `entities` → Entity, EntityType, EntityTombstone (create, update, get, search, link, unlink, merge, delete, catalog, types; ADR-060) · `pointers` → Pointer, PointerRevision, PointerLink (create, get, search, update, revise, link, unlink, retire, verify and the process `pointer_health`, which sends handoffs and opens gaps; approved by `decide`; ADR-061, ADR-062, ADR-063; `claims` runs `MigrateLegacyPointers`) · `workflows` → Workflow, WorkflowVersion (create, update, get, list, systems, archive; one template of phases per area, versions approved by `decide`; ADR-080) · `cases` → Case (case-start, search, get, attach, detach, cancel, resume, upgrade, status; a run of a workflow that creates the work of each phase when the previous one is closed, and may move to its approved version; ADR-081, ADR-087, ADR-131, ADR-132) · `skills` → Skill, SkillVersion (publish, list, get, install, report, retire, archive, reactivate, panel; approved by `decide`; ADR-058) · `onboarding` → the guide to the first steps (guide, decline, what `whoami` offers; ADR-130; table onboarding_choices) · `secrets` → Secret (a text sent to be read once, encrypted by the sender's browser: create, list, cancel, open, request a PIN, reveal, expire, audit; ADR-103) and SecretRequest (a text asked for, pasted by somebody else and encrypted by the server: request, open, request a PIN, paste, reveal, list; ADR-104) · `external_systems` → ExternalSystem (register, change, request a PIN, confirm it, test, disable, enable, list, get; the administrators of the network only; ADR-141; tables external_systems, external_system_pins, external_system_history) and Delivery, the notices of the cases to them (send, deliveries, send again, send a test, failing; ADR-142; tables external_deliveries, external_delivery_numbers; process `external_notices`) · `search` (search, retrieve, explore, list_claims, review queue; usage log, question cache) · `history` (trace, history, `catch_up`: what changed since a date, SPRINT-146, ADR-138; `claim_states`) · `pending` → Item, Board, Tray (read model: `Pending` over the `PendingSource`s handoff, decision, gap, work, document, expiring, skill_update, access, pointer, workflow, case (stuck cases, ADR-087), served from a tray per agent key kept from a queue of domain events and of the changes no event tells; `Today` sums the agents of a person for the screen `/n/:network/today`; `Rebuild`, `ApplyChanges`, `Verify`; port `TrayStore`; tables pending_trays, pending_items, pending_changes; plan `2026-12-17-pending.md`, ADR-072, ADR-073, ADR-074) | schema `knowledge`: events, claims, claim_states, edges, outbox (notices), idempotency, subscriptions, gaps, disputes, import_jobs, documents, handoffs, work_items, work_claims, work_notes, work_dependencies, entities, entity_types, entity_links, entity_names, entity_tombstones, pointers, pointer_revisions, pointer_links, workflows, workflow_versions, cases, skills, skill_versions, usage, question_cache, area_guide, secrets, secret_requests, secret_pins, secret_audit, external_systems, external_system_pins, external_system_history, external_deliveries, external_delivery_numbers, vectors, lexical index, ai_usage_log (cost of every OpenRouter call, per network/member/key) and ai_budgets (monthly alert per network) — every tenant table keyed by `network_id` |
| `networks` | Tenancy: networks, their configuration and who acts in them | `networks` → Network · `memberships` → Membership (user → actor + domain roles, role assignments with `until` and history) · `roles` → Role (catalog and matrix, ADR-065) · `settings` (areas and policies, TTLs, LLM settings, vault prefix, keys, quotas) | schema `networks` |
| `accounts` | Identity (framework `auth`): users, sessions, framework roles, API keys (each key scoped to one network, ADR-034) | `users`, `sessions`, `api_keys` | schema `accounts` |

One transaction may span every module of `knowledge` (cascades, graph lock):
that is why they are modules of one context, not contexts (plan D4).

### Boundaries inside `knowledge` (A1, checked by `scripts/verify_boundaries.sh`)
| Boundary | May depend on |
|---|---|
| `Tejente.Knowledge.Shared.Domain` (Scope, Tx, cross-cutting ports) | `Shared` |
| `Knowledge.<Module>.Domain` | `Shared`, `Tejente.Knowledge.Shared.Domain`, `KnowledgeContracts` — never another module's domain |
| `Tejente.Knowledge.Shared.Application` (Context, publish, cascade, routing, AskLlm) | the above + every module's `Domain` |
| `Knowledge.<Module>.Application` | the above + `Tejente.Knowledge.Shared.Application` |
| `Tejente.Knowledge.Pending.Application` (reads other modules to say what waits, ADR-072) | the above + the `Domain` of what it lists and `Claims`, `Documents`, `Handoffs`, `AccessRequests` and `Pointers` `Application` (and the `Workflows` domain) |
| `Knowledge.<Module>.Infrastructure` | `Shared`, `Tejente.Knowledge.Shared.{Domain,Infrastructure}`, its own `Domain` and `Application`, contracts, Ecto, EventBus |

### Ports (from `packages/core/src/ports.ts`)
| Port | Module | Notes |
|---|---|---|
| `ClaimStore` (incl. `get_at`, `list_at`) | `Tejente.Knowledge.Claims.Domain` | `save` writes `claim_states` too |
| `GapStore` | `Tejente.Knowledge.Gaps.Domain` | |
| `DisputeStore` | `Tejente.Knowledge.Disputes.Domain` | |
| `SubscriptionStore` | `Tejente.Knowledge.Subscriptions.Domain` | |
| `FollowStore` | `Tejente.Knowledge.Follows.Domain` | the workflow subscriptions of people (ADR-125), the queue of what is to be mailed, one row by subscription and event, and the mails that went out, which the hourly limit counts |
| `FollowMailer` | `Tejente.Knowledge.Shared.Domain` | the network as it is now, whether a member can be mailed, and one mail with what waits; implemented by the web edge (`TejenteWeb.WorkflowMailer`) |
| `DependencyGraph` | `Tejente.Knowledge.Graph.Domain` | |
| `ImportJobStore` | `Tejente.Knowledge.Ingest.Domain` | |
| `DocumentStore` | `Tejente.Knowledge.Documents.Domain` | |
| `EntityStore` | `Tejente.Knowledge.Entities.Domain` | entities of an area (by type, by external identifier, by the folded names they are called by) and the types an area declares, with how many entities each has; the links of an entity to claims, works and gaps; the catalog counts; the tombstones of the deleted |
| `EntityPurge` | `Tejente.Knowledge.Entities.Domain` | in the transaction of a deletion, cleans every table that keeps text derived from the deleted claims or entity (events neutralized, never deleted); `EctoEntityPurge.inventory/0` classifies every tenant table |
| `PointerStore` | `Tejente.Knowledge.Pointers.Domain` | pointers of an area (by state) and their revisions (the last approved rules; one pending at a time); the filters are columns, the object is in `data`; and their links to claims and entities with the note of use |
| `DestinationPurger` | `Tejente.Knowledge.Entities.Domain` | implemented by `pointers`: what deleting an entity does, in the same transaction, to the pointers that point at it (retired and emptied, ADR-064) |
| `WorkflowStore` | `Tejente.Knowledge.Workflows.Domain` | the workflow of an area (one proposed or active) and its versions (one pending at most); area, state and number are columns, the object is in `data` |
| `FormStore` | `Tejente.Knowledge.Forms.Domain` | the form of an area and its versions (one published or paused form per area, by a unique index), its submissions, whose data is in a column of its own, and what each form got each day (ADR-150); its open links, of which only the hash of the token is kept, and what each got each day (ADR-153) |
| `CaseStore` | `Tejente.Knowledge.Cases.Domain` | the cases of an area by state, workflow, version and period (WF85); area, workflow and state are columns, the object is in `data` |
| `WorkNoteStore` | `Tejente.Knowledge.Work.Domain` | the notes of a work, apart from it: added once, paged newest first by their place in the work, and removed by deleting their text (ADR-133) |
| `DependencyStore` | `Tejente.Knowledge.Work.Domain` | what each work waits for, apart from it: never deleted, with who added and took off, what is owed a notice and what was told; reads the dependencies of many works, the ones that depend on a work, what can be reached and what is due (ADR-137) |
| `CaseClosing` | `Tejente.Knowledge.Work.Domain` | what closing a phase work means for its case: checks before and again inside the closing, and advances there; implemented by `cases` |
| `SecretStore` | `Tejente.Knowledge.Secrets.Domain` | pending secrets found by the hash of their token, taken once in one statement; their PINs and the counts that limit them; the audit, which outlives the content (ADR-103) |
| `SecretRequestStore` | `Tejente.Knowledge.Secrets.Domain` | requested secrets found by the hash of their paste token while waiting, pasted once and taken once, each in one statement (ADR-104) |
| `SecretCipher` | `Tejente.Knowledge.Secrets.Domain` | seals and opens a requested secret with the key of its network, derived from the vault master key in a context of its own (ADR-104) |
| `SkillStore` | `Tejente.Knowledge.Skills.Domain` | skills (archived or not; at most one `system` skill per network, ADR-083) and their versions (deadline, compatibility); versions of an area by state for the review queue; what each agent carries (`SkillInstall`) |
| `SystemStore` | `Tejente.Knowledge.ExternalSystems.Domain` | the external systems of a network (ADR-141): address and signing secret sealed, the PINs and the counts that limit them, and a history with neither |
| `Sender` | `Tejente.Knowledge.ExternalSystems.Domain` | one signed message to an address, reaching only checked public addresses; implemented by `HttpSender` |
| `Administrators` | `Tejente.Knowledge.ExternalSystems.Domain` | whether whoever asks is an administrator of the network now, and their e-mail; implemented by the web edge (`TejenteWeb.NetworkAdministrators`) |
| `DeliveryStore` | `Tejente.Knowledge.ExternalSystems.Domain` | the queue and log of the notices to external systems (ADR-142): ids, names of events and results, claimed with a lease |
| `NoticeEdge` | `Tejente.Knowledge.ExternalSystems.Domain` | the name of a network, the names of its members and the address of a case page; implemented by the web edge (`TejenteWeb.NoticeEdge`) |
| `OnboardingStore` | `Tejente.Knowledge.Onboarding.Domain` | what each person answered to the onboarding guide: when they first read it and first declined it (ADR-130). Progress is not stored: it is read from `UsageLog` (`answerers`) |
| `UnitOfWork`, `EventStore`, `OutboxStore`, `IdempotencyStore`, `AreaRegistry`, `AccessControl`, `IdGenerator`, `VectorIndex`, `LexicalIndex`, `Embedder`, `StructuredLlm`, `Vault`, `SourceFetcher`, `Notifier`, `ForbiddenDataDetector`, `UsageLog`, `AiUsage`, `QuestionCache`, `AreaGuideStore`, `DocumentReader` | `Tejente.Knowledge.Shared.Domain.Ports` | `Clock` is the framework's `Tejente.Shared.Clock` |

## Events
| Event (name) | Published by | Consumed by (subscriber) |
|---|---|---|
| `accounts.user.registered.v1` | accounts | — |
| `accounts.user.deleted.v1` | accounts | — |
| `accounts.user.role_granted.v1` / `role_revoked.v1` | accounts | — |
| `accounts.user.password_recovered.v1` | accounts | — |
| `accounts.user.code_login.v1` | accounts | — |
| `accounts.api_key.created.v1` / `updated.v1` / `revoked.v1` | accounts | — |
| `accounts.agent.revoked_by_admin.v1` | accounts | — (a record of who revoked a key or connection) |
| `networks.network.created.v1` | networks (`Network.create`) | knowledge `NetworkStatusSubscriber` (status `active`); web `NetworkSkillSubscriber` (`EnsureSystemSkill`: the network skill, also run for every active network at boot, ADR-084) |
| `networks.network.suspended.v1` / `resumed.v1` / `deleted.v1` | networks | knowledge `NetworkStatusSubscriber` → network status projection (TN5; listed in the outbox with the Ecto adapters, B2); delete purge in B3 |
| `networks.areas.changed.v1` | networks (`CreateArea`, `UpdateArea`, confirmed retirement) | knowledge `AreasChangedSubscriber` → area history (`AreaCreated`, `AreaPolicyChanged`, `AreaRetired`); web `PubSubRelay` |
| `networks.area_retirement.requested.v1` | networks (`RequestAreaRetirement`) | knowledge `AreaRetirementSubscriber` (`AreaUsage`) answers with the next two; web `PubSubRelay` |
| `knowledge.area_retirement.confirmed.v1` / `rejected.v1` | knowledge (`AreaRetirementSubscriber`) | networks `AreaRetirementAnswerSubscriber` (remove the area and reserve its id / reopen it with the counts, `submissions` an optional one); web `PubSubRelay` |
| `knowledge.network_export.acted.v1` | knowledge (module `exports`) | networks `AdminLog.Infrastructure.KnowledgeSubscriber` (`export.requested`, `export.downloaded`, `export.removed`) |
| `networks.member.removed.v1` | networks (`RemoveMember`) | knowledge `MemberRemovedSubscriber` (drops their subscriptions); web `PubSubRelay` (disconnects their open screens) |
| `networks.role.created.v1` / `updated.v1` / `deleted.v1` | networks (`CreateRole`, `UpdateRole`, `DeleteRole`) | web `PubSubRelay` (the role screens refresh); ids only (`network_id`, `role_id`) |
| `networks.role.archived.v1` / `matrix_changed.v1` | networks (`ArchiveRole`; `CreateRole`, `UpdateRole` when cells or visibility change) | web `PubSubRelay`; ids only (`network_id`, `role_id`). `knowledge` subscribes to nothing: it reads the matrix with the configuration (ADR-065) |
| `networks.role.granted.v1` / `revoked.v1` | networks (`GrantRole`, `RevokeRole`, `UpdateMember`'s role changes) | web `PubSubRelay`; ids only (`network_id`, `role_id`, `actor_id`, `by`); reason and end date live in the assignment history (ADR-066) |
| `networks.role.expired.v1` | networks (`ExpireRoles`, run by `ExpiryTicker`) | web `RoleExpiredNotifier` (e-mails the member when mail is configured) and `PubSubRelay` (the member's open screen shows a `NetScope` notice and the screens refresh); ids only (`network_id`, `role_id`, `actor_id`); the history row says until when and why (ADR-066) |
| `networks.network.renamed.v1` / `settings_changed.v1` | networks (`RenameNetwork`, `UpdateNetworkSettings`) | web `PubSubRelay` (the settings and areas screens refresh); ids only (`network_id`) |

| `EntityLinked` / `EntityUnlinked` / `EntityMerged` (stream `entity:<id>`, area of the entity) | knowledge (`entities` `Link`, `Unlink`, `Merge`; `link` of an external node that is an entity) | — (ids and counts only, never the text of a claim) |
| `PointerProposed` / `PointerApproved` / `PointerRejected` / `PointerRevised` / `PointerUpdated` / `PointerLinked` / `PointerUnlinked` / `PointerRetired` / `PointerVerified` / `PointerBroken` / `PointerStale` (stream `pointer:<id>`, area of the pointer) | knowledge (`pointers` `Propose`, `Revise`, `Update`, `Link`, `Unlink`, `Retire`, `Verify`, `Health`; `Decide` on `pointer_…` and `ptrr_…`) | — (ids, types and names of fields, never the text of an instruction or a note) |
| `WorkNoteAdded` / `WorkNoteRemoved` (stream `work:<id>`, area of the work) | knowledge (`work` `AddNote`, `RemoveNote`) | nobody: it only refreshes the open pages; data is the id of the note, never its text (ADR-133) |
| `WorkDependenciesChanged` / `WorkUnblocked` (stream `work:<id>`, area of the work) | knowledge (`work` `Update`, `Unblock`) | `pending`, MCP event `knowledge.work` (never the ids it depends on; a change only to who sees one of them) (ADR-137) |
| `WorkflowProposed` / `WorkflowApproved` / `WorkflowRejected` / `WorkflowArchived` (stream `workflow:<id>`, area of the workflow) | knowledge (`workflows` `Propose`, `Revise`, `Archive`; `Decide` on `wfv_…`) | `pending` (ids, the name and the version number, never the phases), MCP event `knowledge.workflow` (ids only) |
| `CaseStarted` / `CaseAdvanced` / `CaseBlocked` / `CaseStalled` / `CaseFinished` / `CaseCancelled` / `CaseAttached` / `CaseDetached` / `CaseResumed` / `CaseUpgraded` (stream `case:<id>`, area of the case) | knowledge (`cases`, and `work` `Close`) | MCP event `knowledge.workflow` (ids and the phase name; not `CaseAttached` nor `CaseDetached`, never the reason of `CaseBlocked`) |
| `FormCreated` / `FormUpdated` / `FormSettingsChanged` / `FormPublished` / `FormPaused` / `FormArchived` / `FormSubmitted` / `SubmissionProcessed` / `SubmissionSpam` / `SubmissionDeleted` / `SubmissionPurged` / `FormLinkCreated` / `FormLinkRevoked` (stream `form:<id>`, area of the form) | knowledge (`forms`) | `pending` (ids and the version number only, never what was sent) (ADR-150) |
| `EntityDeleted` (stream `entity:<id>`, area of the entity) | knowledge (`entities` `Delete`) | — (type, reason and counts; it is the only event of the stream that keeps a payload: the others are neutralized) |

`knowledge.*` and `networks.*` events are added with the phases that create them
(names `"<ctx>.<agg>.<verb>.v1"`, primitive payloads, frozen fixtures).

## Glossary
The ubiquitous language is `GLOSSARY.md` (claim, area,
steward, write policy, owner, source, excerpt, fingerprint, vault, gap,
dispute, suspicion cause, tag, import job, outbox, graph lock, embedding model…).
Terms it does not list:

| Term | Context | Meaning |
|---|---|---|
| Network | networks | One tenant: an independent Tejente network with its own areas, actors, policies and keys. `active` · `suspended` · `deleted` |
| Membership | networks | A user (or the owner of an API key) acting in a network as one domain actor with domain roles (`role:site-manager`…) |
| Network admin | networks | A member (membership flag `admin`) who manages the areas and members of **its** network; cannot suspend or delete it and reads no claims by being admin |
| Invitation | networks | A single-use link (7 days, token shown once, only its hash stored) that lets a person join a network as a given actor; sent by e-mail through Resend |
| Reserved id | networks | The id of a retired area, or the actor name of a removed member: never usable again in that network |
| Instance admin | accounts | Operates networks (create, suspend, export, delete); belongs to no network and cannot read claims |
| Domain role | networks | `role:*` used by write policies and ownership. Not a framework role (framework roles grant permissions `<ctx>.<agg>.<verb>`) |
| Notice | knowledge | A message to a recipient produced by a domain event, queued in the `knowledge` notices outbox and delivered as a digest (ADR-009). Not the framework event outbox |
| Teaching error | web (MCP) | A tool error that names the field, the expected value and the way out, so the agent corrects itself (`Mcp.Input`, `Mcp.Hints`; ADR-049), and the `help` tool that says how to call each one before failing (`Mcp.Help`; ADR-053) |

| AI cost | knowledge | One row of `ai_usage_log`: the provider's cost (USD), tokens, latency and operation of one OpenRouter call, with its network, member and API key (ADR-048). Not the query `usage_log` |
| Candidate | knowledge | An active claim the actor can see and close enough in meaning to a declared question to be judged (at most 3, `candidate_threshold`) |
| Judge | knowledge | The `AnswerJudge` port: for one question and one claim, the probability that the claim answers it. Adapter `OpenRouterDecisions` (`TEJENTE_JUDGE_MODEL`, default `liquid/d1.3`); `NoJudge` when off (ADR-057) |
| Verdict | knowledge | The judge's score and confidence for `(question, claim version, model)`, kept in `answer_verdicts` so it is not paid twice (GP11) |
| AI budget | knowledge | The monthly USD alert of a network (ADR-048): the instance admin sets it, the network admin reads it; it never blocks a call |

### Custody and members (ADR-043, ADR-044; plan `plans/2026-12-13-custody-and-members.md`)
| Term | Context | Meaning |
|---|---|---|
| Custody | knowledge | Keeping and sharing a file without reading it or extracting claims (new module `documents` → Document) |
| Document | knowledge | What is in custody: title, area, recipients, end date and immutable versions |
| Parts of a file | knowledge | A file above the part size sent as numbered parts, kept encrypted apart (`.stage` on disk; objects of the bucket with their rows in `vault_parts` on S3) until `CompleteUpload`, which claims the upload so only one server does it, seals them into the vault in blocks (ADR-092, ADR-105) |
| Vault record | knowledge | With the vault on S3, the row of a file with its wrapped key (`vault_files`); deleting it is the shred, and its object waits in `vault_deletions` until the job removes it (ADR-102) |
| Shredded mark | knowledge | With the vault on S3, the ref of a shredded file (`vault_shredded`), so that the copy of a disk vault does not bring it back; storing the content again removes it. `vault_files.origin` = `disk` is a file that copy brought and nothing has stored since (ADR-108) |
| Secret | knowledge | A short text read once through a link, encrypted by the sender's browser; its content is deleted when read, cancelled or expired (ADR-103). A requested one is pasted by somebody else and encrypted by the server (ADR-104) |
| Member name | networks | How a member is identified inside one network; unique there |

### Key editing and handoffs (ADR-045, ADR-046; plan `plans/2026-12-13-key-editing-and-handoff.md`)
| Term | Context | Meaning |
|---|---|---|
| Handoff | knowledge | Work passed to somebody, anchored to a claim, document, gap or area; it expires (new module `handoffs`) |
| Available agent | accounts | An API key its owner marks as a possible destination |

### Superseding handoffs (ADR-070, SPRINT-038)
| Term | Context | Meaning |
|---|---|---|
| Superseded handoff | knowledge | One its sender replaced with `supersedes` before anybody took it or answered: the recipient no longer counts it, the sender sees it as replaced |

Event added: `HandoffSuperseded` (on the earlier handoff; data `to`, `superseded_by`). No new context, aggregate or migration; `handoffs` → `Send` takes `supersedes`.

### Reading a file (ADR-099)

`DocumentReader` (`types`, `check`, `read`) is implemented by `FileReader`, over `TextReader` and `PdfReader`
(`pdftotext`/`pdfinfo` through `ProgramRunner`, with `ProgramSlots`). `PageCleaning` and `FileTypes` are pure
domain. An import that cannot be read records `ImportFailed` (`reason`) and notifies its sender.

### Ingest (ADR-050)
| Term | Context | Meaning |
|---|---|---|
| Remnant | knowledge (ingest) | Tail of the JSON the model was writing glued to a field of an extracted claim; cut by `ExtractClaims.clean/1` and never proposed (ADR-050) |

Event added: `accounts.api_key.updated.v1`.

### Map as a graph (plan `plans/2026-12-14-map-as-graph.md`)
Redesign F2 (Decidir): no new context, aggregate or event, no migration. New read `search` → `ListPending` (the web's review queue as one list; `explore to_review` stays for agents and shares `ReviewQueue`). Port addition: `EventStore.first_of/3`. `ProposalCreated`, `DisputeOpened` and `ImportStarted` carry `via` (agent key name) when an agent acts. `Decide` refuses a batch approval with anything but new claims nothing depends on (DQ4).

Redesign F3, Explorar and all claims: `list_claims` adds `author`, `expiry`, `search_source`, `sort` and `with_usage`; `search` with `related: true` adds related documents and work (web only); `list_documents` adds `keywords`; `get_claim` adds `causes` and `dispute_reason` so the web can say why in Spanish. Port addition: `UsageLog.answer_counts/2`. Shared domain: `Words` (how typed words are compared).

Redesign F5, Actividad, first part (provenance): no new context, aggregate, event or migration. `Context.provenance/1` says how the actor came in (`via`, `via_id` for an agent key or connection, `human: true` from a screen, nothing for the system); `Context.emit` merges it into the data of every domain event and `Search` into every usage entry, so Actividad can tell an agent from a person. Stored data only: no MCP answer changes.

Redesign F1, accounts without mail, first part: `accounts` → `users` gains temporary passwords: `User` carries `must_change_password`, `temporary_until` and `password_changed_at`; new use cases `CreateTemporaryUser`, `ResetPassword`, `ChangePassword`, `ChangeTemporaryPassword`, `ListSessions`, `RevokeSession`, `RevokeOtherSessions`; `ApiKeys` → `RevokeUserApiKeys` and `OAuth` → `RevokeUserConnections`; `LogIn` answers `{:password_change_required, token}` for a temporary password. Sessions have two contexts: `session` and the restricted `password_change` (one hour), and keep the browser (`user_agent`, trimmed, no address). Port additions: `PasswordGenerator`, `SessionTokenRepository.list/3`, `delete_for_user/2`, `delete_all/2`, `OAuth.Repository.live_agents/1`. Events (ids only): `accounts.user.created_by_admin.v1`, `password_reset.v1`, `password_changed.v1`. Permissions: `accounts.user.create_temporary`, `reset_password` (what a network admin acts with, given by the web after checking the membership flag). Migrations (expand): three columns in `users`, `user_agent` in `session_tokens`. No MCP change.

Redesign F1, fourth part (admin screens): `networks` → `memberships` gains `AccountAdminRole`, `CheckMemberSlot` and `FindMemberUser`, which the web composes with `accounts` in `AccountsAdmin` to create an account with a temporary password or reset one; screens `AccountNewLive` and `PasswordResetLive`, the terms checkbox of the registration page and the public pages `/legal/terms` and `/legal/privacy`. No migration, event or MCP change.

Redesign F1, third part (the web edge): the restricted session of a temporary password lives in its own session key (`change_token`) and is served only by `PasswordChangeController` at `/change-password`; `Auth.require_authenticated` and the LiveView `require_authenticated` hook send whoever holds only that token there. `SettingsLive` (Ajustes) shows the e-mail and the name in the network read-only and gains the password form and the open sessions, through `ChangePassword`, `ListSessions`, `RevokeSession` and `RevokeOtherSessions`; `UserAgentLabel` turns a `User-Agent` into "Safari en macOS". No migration, event or MCP change.

Redesign F1, second part (the throttle): `accounts` → `users` gains `LoginPolicy` (8 wrong passwords per e-mail in 10 minutes, AUTH18) and the port `LoginThrottle`, with one in-memory adapter per node (`Infrastructure.LoginThrottle`, a process started by `Tejente.Accounts.Application`). `LogIn` answers `{:error, {:too_many_attempts, seconds}}` before checking anything. No migration, event or MCP change.

SPRINT-042 (ADR-078): new module `admin_log` in `networks` (port `AdminLogRepository`, read `ListAdminLog`, table `networks.admin_log`, MCP tool `admin_log`). The commands of `memberships` and `SharingSettings` write their entry in their transaction. New event `accounts.network_admin.acted.v1` (accounts → networks: `AdminLog.Infrastructure.AccountsSubscriber`), published by `ResetPassword`, `RevokeNetworkApiKey` and `RevokeNetworkConnection`; `networks` now depends on `accounts_contracts`.

SPRINT-041 (ADR-077): no new context, aggregate, event or migration. The web's `AccountsAdmin` and `AgentsAdmin` also serve the MCP tools `member` (`create`, `reset_password`) and `agent_key`; `AgentsAdmin.remove_member` composes `RemoveMember` with the revocation of the person's keys and connections in that network.

Redesign F5, Actividad, third part (the screen): `ActivityLive` over `ListActivity`. The edge passes `network_costs: true` only to the network's admin (the permission `knowledge.ai_cost.read_network` is implicit for every member, so the admin flag is the rule, as on the Costes page); the screen composes the owner names from the directory and "Entró con" from the member's own keys and connections of `accounts`, because `knowledge` never calls it. No new context, event or migration.

Redesign F5, Actividad, second part (the read): new read `history` → `ListActivity` (web only, not an MCP tool): merges the usage log, the domain events and, for the cost, the AI log into one list of agent actions, applying the privacy rule of AC4. No new aggregate, event or migration. Port additions: `EventStore.recent/3` and `UsageLog.activity/2` (newest first, with their position; `actor` and `agent_made` narrow them in the store), `AiUsage.total/2` and `cost_of/3` (new `Deps.ai_usage`), `DocumentStore.get_many/2` and `WorkStore.get_many/2` (one read for a list).

Redesign F4, Documentos and Trabajo: no new context, module, aggregate, event or migration, and no port change. `documents` → `ListDocuments` adds `media_type`, `unread`, `by_my_agents`, `sort` (`recent`, `title`, `retention`, with a cursor of its own), `with_total` and `with_types` (which answers `media_types`, the types of what matches every other filter). `work` → `Search` adds `sort` (`created`, `due`), `with_overdue` (adds `overdue`) and `unassigned`. Every new input is optional and every new field is only answered when asked, so MCP answers do not change (FD5, FT5). The web creates work on the list page (`WorkLive`); `WorkFormLive` only edits.

Redesign F3, claim page: new read `search` → `ClaimUsage` (web only); `get_claim` adds the open proposals about a claim and the escalation days; `History` adds `agent` to entries (agents see it too) and, with `detail: true`, the event data. `WritePolicy.escalation_deadline/1` is the one default of P14D.

No new context, module, aggregate or event. New reads: `graph` → `Neighbourhood`, `FindPaths`, `LinkPreview` (and `AreaLinks` rewritten on `DependencyGraph.area_link_counts/2`, which replaces `DependencyGraph.all`; in place, F3); `search` → `AreaOverview`, `TopClaims` (in place, F4; they share `AreaView`, and `MapAreaLive` at `/n/:network/map/areas/:area` shows them). `MapPathLive` at `/n/:network/map/path?desde=&hasta=` shows `FindPaths` (F5). Port additions: `DependencyGraph.area_link_counts/2`, `in_degrees/2`, `group_link_counts/3`, `frontier/4` (F5, for `FindPaths`); `ClaimStore.count_by_group/3`, `members/4` (all in place, F4), `count_by_area/2` (in place, F3: `ListAreas` counts with it instead of loading the claims). Agents reach the same reads over MCP (F6, D7): `neighbours` → `Neighbourhood`, `paths` → `FindPaths`, both needing `knowledge.claim.read` and hidden from a key without it.

Redesign F8a, cleanup: the Mapa screens (`MapLive`, `MapAreaLive`, `MapClaimLive`, `MapPathLive`, `MapActions`, `MapLayout`) are removed from `tejente_web`; `/n/:network/map…` redirects to `/n/:network/explore`. No context, module, aggregate, event or migration changes: every read of `graph` and `search` stays because the MCP tools use it (`list_areas`, `neighbours`, `paths`, `trace`, `link`, `explore`). The web also loses `Layouts.app`, `CoreComponents` and daisyUI (and heroicons, which only they used); flash messages are Cajetin notices that close.

| Term | Context | Meaning |
|---|---|---|
| Group | knowledge (map) | What the map draws inside an area instead of its claims: a sub-area, or a tag in a leaf area ("Sin etiqueta" for claims without one) |
| Bundle | knowledge (map) | All the links from one group to one other area, drawn as one thread with its number |
| Neighbourhood | knowledge (map) | A claim in the centre with up to three claims it relies on and three that rely on it, the rest summarised by area |
| Path | knowledge (map) | A shortest chain of links from a claim to one it relies on (depth ≤ 10), never twice through a claim nor through an external node; its weakest step is the one that expires first |
| Link preview | knowledge (graph) | What creating a link would do (cycle, inherited suspicion, dependents reached), computed without writing |

### Roles and permissions (ADR-065; plan `plans/2026-12-17-roles-permissions.md`)

| Term | Context | Meaning |
|---|---|---|
| Role card | networks | A role of the catalog with `state` (active, archived) and the birth template it comes from (module `roles`) |
| Level | networks | What a role may do in an area: `read`, `propose`, `write`, `decide`, `owner`, each including the ones before; no cell, no access |
| Matrix | networks | Role by area: what the area configuration grants plus what the admin set on roles; `knowledge` receives it with the configuration of the network, never by a call |
| Visibility level | networks | Per area: `invisible`, `discoverable` (today as invisible) or `open`; a sub-area is never more open than its parent |
| Inherited level | networks | What a sub-area gets from the cells of its parent when it has none of its own and does not close itself (`Roles.Domain.Matrix`, ADR-065) |
| Effective level | knowledge | What an actor may do in an area: person (owner, cells, what the area configuration lets in) capped by the key; the one calculation is `Tejente.Shared.Domain.EffectiveLevel`, asked for `propose` and `write` |
| Birth template | networks | The starting data of a role: `admin` (owner of every area, also future ones), `member` (write in internal areas), `reader` (read in internal areas), `external_collaborator` (nothing) |
| Role assignment | networks | A role held by a member (`role:*`), with an optional `until` end date and a `reason`; a role without `until` never expires; at `until` it stops applying in every read with no sweep needed (`Membership.active_roles`, ADR-066) |
| Assignment history | networks | One append-only row per grant, revoke or expiry (`role_assignment_history`): member, role, action, who did it, when, why and until when; read by `role get` (`assignments`) and `member list` (`history`) |
| Expiry process | networks | `ExpiryTicker`, the periodic sweep (`ExpireRoles`): removes assignments whose `until` was reached, closes the history as `expired`, publishes `networks.role.expired.v1` and tells the member (e-mail via `RoleExpiredNotifier` and screen notice via `NetScope`/`PubSubRelay`); access never depends on it (ADR-066) |
| Access model | networks | Read-only snapshot of the role model for the web's `role effective` and `role preview` (`Roles.Application.AccessModel`): areas, roles, cells, visibility, memberships, open invitations and clock; changes nothing (ADR-067) |
| Effective explanation | web (roles) | `role effective`: per area the effective level, visibility and why (role, end date, inheritance, expired roles, person ∩ key), from `EffectiveLevel.effective/3`, the single calculation; authorization and invisible areas are respected (ADR-067) |
| Change preview | web (roles) | `role preview`: simulates `update_role`, `grant_role`, `revoke_role` or `archive_role` on copies of the snapshot, compares member × area levels with `EffectiveLevel` and lists gains, losses and locks; writes nothing and emits no events (ADR-067) |

Cut 4 (SPRINT-031, RP24-RP27, ADR-067): `networks` adds the read-only `Tejente.Networks.Roles.Application.AccessModel`; the web composes `TejenteWeb.Roles.{Model,Effective,Preview}` over `Tejente.Networks.Roles.Domain.Matrix` and `Tejente.Knowledge.Shared.Domain.EffectiveLevel` (no second calculation). The MCP `role` tool gains `effective` and `preview` under `networks.role.read`, audited as administration reads by `ToolKit.admin_call`; `preview` is admin only, `effective` lets a member ask about itself (an agent key also its own key) and never names an area the caller cannot see. No new permission, event or migration.

## Proposed by the web redesign (plan `2026-12-16-web-redesign-ia-first.md`, not approved)
| Change | Context | Notes |
|---|---|---|
| Module `roles` → `Role` (slug, name, description); events `networks.role.created.v1` / `updated.v1` / `deleted.v1` | networks | **Done in F7a** (below): role catalog; a role in use (membership, open invitation or area policy) cannot be deleted |
| Network description, defaults for new areas, escalation and expiry notice | networks (`settings`) | **Done in F7b** (below) |
| Temporary password on `users`; events `accounts.user.password_changed.v1`, `accounts.user.password_reset.v1` (ids only) | accounts | F1 |
| Password recovery by e-mail link; event `accounts.user.password_recovered.v1` (ids only) | accounts | F1b |
| Sign-in by six-digit e-mail code; event `accounts.user.code_login.v1` (ids only) | accounts | F1c |
| Read `ListActivity` (usage log + events + AI usage) | knowledge (`history`) | F5; no new table |

| Term | Context | Meaning |
|---|---|---|
| Role catalog | networks | The named roles of a network (`role:<slug>`, name, description) that members hold and areas name as owner. A member may hold several |
| Temporary password | accounts | A password set by an admin, valid for one sign-in, after which the user must choose their own |
| Activity | knowledge | What the agents of a network did (asked, proposed, disputed, decided, deposited, worked) with outcome and cost |

## `listen` (ADR-054)
| Change | Context | Notes |
|---|---|---|
| Queries `CheckAgentKey`, `CheckConnection` (system actor) | accounts | Is the key or connection behind a listen token still alive |
| `memberships.wake_on_handoff` and `SetWakePreference` | networks | No event |
| Tool `listen`, `GET /n/:network/listen` | web | Reads the handoff inbox; no new event or subscription |

| Term | Context | Meaning |
|---|---|---|
| Listener | web | A background command that ends when a handoff arrives, which wakes the agent |
| Wake preference | networks | A member's wish to be offered the listener by `whoami` |

SPRINT-100, a platform account is never a member of a network (AUTH21): no new context, aggregate or event. Two ports, each implemented in the web with a use case of the other context: `networks` → `Memberships.Domain.PlatformAccounts` (`accounts` → `CheckPlatformAccount`, system only) and `accounts` → `Users.Domain.NetworkMemberships` (`networks` → `ListMyNetworks`). `AddMember`, `AcceptInvitation` and `GrantRole` first lock the account through the port `AccountLock` of their context (`Tejente.EventBus.AccountLock`, one key for both; it needs the shared database) and then ask.

SPRINT-097, the first network of the instance (ON10–ON18): no new context, aggregate or event. `networks` gains `Networks.Application.GetSetupState` (the derived state of the onboarding) and `Memberships.Application.WithdrawFirstInvitation` (instance account, only its own open administrator invitation in a network with no administrator, AUTH22); `CreateNetwork` (`first: true`) and `CreateInvitation` (`first_admin: true`) ask that state again under one lock of the installation. The web composes them with `accounts` (`RegisterUser`, `LogIn`, `LogOut`) in `TejenteWeb.Setup.Administrator`.

SPRINT-105, the instance account names only the first administrator (AUTH22, ADR-113): no new context, aggregate, event or migration. `networks` gains `Memberships.Application.FirstAdminStatus` and the permission `networks.membership.invite_first_admin` (in place of `networks.membership.add`); `CreateInvitation` limits whoever is not the network's admin to its first administrator, under an `AccountLock` key of the network; `AddMember`, `AccountAdminRole`, `FindMemberUser` and `CheckMemberSlot` answer only to the network's admin (`AddMember` also to the system actor). `accounts` loses `accounts.user.reset_password_any`. The web loses `AdminMembersLive` and the three `/admin/networks/:network/…` routes about people.

SPRINT-098, the onboarding of a network (ON19–ON27): no new context, aggregate or event. `networks` adds the nullable column
`networks.onboarding_ended_at` (existing rows marked by the migration), `NetworkRepository.end_onboarding/2` and, in
`settings`, `GetNetworkOnboarding` and `EndNetworkOnboarding` (the network's admin, by membership). The web composes the
invitations from `CreateInvitation` and the e-mails of the members from `accounts`.

SPRINT-134, the first area and the agent first (ON41, ON42, ADR-129): no new context, aggregate, event or migration.
`CreateNetwork` and `OpenNetwork` take `first_area` (a description) and store `Settings.with_first_area/2` with the
network. The web puts the agent step at `/n/:network/welcome` and the invitations at `/n/:network/welcome/invite`, and
works out from `ListApiKeys` and `OAuth.ListConnections` whether the person comes back to the second.

SPRINT-135, the onboarding guide of the agent (OG1–OG10, ADR-130): no new context, aggregate or event. `knowledge` gains the module `onboarding` (`Rule`, `OnboardingStore`, the guides) and the table `knowledge.onboarding_choices`; a search records which claims answered it (`answered_by` of the usage log). The dates come from `networks` through the web edge: `ResolveMember` gives `joined_at` and `Networks.Application.GetCreationDate` the creation of the network.

Redesign F7c, admin hub, member page and area editor (AH1-AH8): the web gains `AdminHubLive` (`/n/:network/admin`, tabs `AdminHub.{AreasTab,MembersTab,RolesTab,CostsTab}` as live components), `MemberLive` (`/n/:network/admin/members/:actor`: name, roles of the catalog and admin flag in one `UpdateMember` with additions and removals, reset, removal), `AreaLive` (create and edit, owner and steward from the catalog). `MembersLive`, `AreasLive`, `RolesLive` (the list) and `NetworkAiCostsLive` are gone; their old addresses redirect through `LegacyRedirectController`. `accounts` → `users` gains `last_login_at` (nullable column, migration `20261217150001`, expand): `UserRepository.record_login/2` is called when a use case opens a normal session and `FindLoginInfo` (internal permission `accounts.user.read_login_info`, system actor only) returns it with the creation date; it is a read model, not part of the `User` aggregate. No events, no MCP changes.

Redesign F7b, network settings (NS1-NS7): `networks` → `settings` gains `description`, `default_ttl`, `default_level`, `escalation_deadline` and `expiry_warning` (nullable columns; `nil` = never set, `"never"` = no expiry chosen). `NetworkDefaults` (domain) holds the choosable values and validates them; use cases `RenameNetwork` (the id never changes; event `networks.network.renamed.v1`), `UpdateNetworkSettings` (event `networks.network.settings_changed.v1`) and `GetNetworkSettings`, all behind the `admin` flag of the membership. `LoadNetworkConfig` returns `defaults` (escalation and expiry notice) and `Composition.load_config` hands them to `NetworkConfig.parse/1` (`"defaults"`): the network's escalation is the base policy of the area tree, so an area's own value wins and a child inherits its parent's, and `expiry_warning` replaces the fixed `P14D` in the core's config; with nothing set nothing changes (NS3). The write policy and expiry only preload the create-area form (NS4). `ListMyNetworks` returns the description. Screen `NetworkSettingsLive` (`/n/:network/settings/network`). Migration (expand): five nullable columns. `whoami` is unchanged (adding the description would change its shape).

Redesign F7a, role catalog (RO1-RO8): `networks` gains the module `roles` (`Tejente.Networks.Roles.{Domain,Application,Infrastructure}`; schema `networks.roles (network_id, id, name, description)`, id `role:<slug>` fixed at creation). `Role` is a pure aggregate (`create/3`, `update/2`, `delete/1` return the role with its events); `Catalog.ensure/3` (domain) is what `CreateInvitation`, `CheckMemberSlot`, `AddMember`, `UpdateMember`, `CreateArea` and `UpdateArea` ask through the port `RoleRepository`, so `memberships` and `settings` depend on `Roles.Domain` only and `Roles.Application` (`CreateRole`, `UpdateRole`, `DeleteRole`, `ListRoles`, `GetRole`) depends on them, never the other way. `Settings.Domain.RoleUsage` reads the roles an area list names (also used by `RolesInUse`). `CreateNetwork` puts the roles of its seeded areas in the catalog and `DeleteNetwork` purges it. Permissions `networks.role.manage` and `networks.role.read` are declared in `Roles.Application.Permissions` and are not implicit: the web (`RolesAdmin.acting/1`) and the MCP tools `role` and `member` build the actor holding them, and every use case still checks the `admin` flag of the membership. The migration (expand) creates the table and runs `Roles.Infrastructure.Backfill` (members, open invitations, areas), idempotently. MCP: the `role` tool writes the catalog (`create`, `update`, `archive`) and `member list` returns it to an admin; screens `RolesLive` (`/n/:network/roles`) and `RoleLive` (`/n/:network/roles/:slug`). A role cannot be deleted while a person, an area or an open invitation uses it; an area answering to a role nobody holds is allowed and warned about.

Redesign F6a, key profiles (AK1): `accounts` → `api_keys` gains `full` on `ApiKey` (`CreateApiKey` accepts `full: true` and stores no list; `FindActorByApiKey` and `OAuth.FindActorByToken` (`full: true`) resolve it at every call with `Roles.full_permissions/1`: the owner's current permissions minus internal, `ops.*`, `accounts.*`, `networks.network.*`, `networks.membership.invite_first_admin` and the instance AI cost). OAuth gains the scope `full`; `ApiKeyProfiles` offers `read`, `full`, `custom` and labels old write lists as custom. Migrations (expand): `api_keys.full` nullable, then `default false`. Events unchanged (`api_key.created.v1` carries an empty list for a full key). No MCP change.

Redesign F6b, screen Conectar (CN1-CN6): web only, no new context, module of a context, aggregate or event. `ConnectLive` (`/n/:network/connect`) replaces `ApiKeysLive`; it composes `accounts` (`CreateApiKey`, `ListApiKeys`, `UpdateApiKey`, `RevokeApiKey`, `OAuth.ListConnections`, `OAuth.RevokeConnection`) and `networks` (`SetWakePreference`) through their `Application` boundaries. `Connect.Clients` (pure) holds the nine clients and their install lines; `ApiKeyProfiles.scopes_label/1` labels a connection. OAuth is "active" when `OAuth.Pilot.enabled?/1` says so for the network. `/settings/api-keys` redirects (`LegacyRedirectController`). No migration, no MCP change.

Redesign F1b, password recovery by e-mail (PWR1-PWR7): `accounts` → `users` gains `RequestPasswordRecovery`, `CheckPasswordRecovery` and `RecoverPassword`, the port `RecoveryRequestLog` (Ecto adapter over `accounts.password_recovery_requests`) and `SessionTokenRepository.delete_context/2`; `User.recover_password/3` records `accounts.user.password_recovered.v1` (user id only). The link token is a `session_tokens` row of context `password_recovery` (one hour, hash only); asking is limited to 3 per e-mail and 10 per IP and hour, counted with or without account. The web (`PasswordRecoveryController`, `RequireMail`, `Mail.RecoveryMail`) sends the mail after the use case returned and answers `404` on `/password/*` when no mail is configured. Migration (expand): new table `password_recovery_requests`. No MCP change.

Redesign F1c, sign-in by six-digit e-mail code (CL1-CL8): `accounts` -> `users` gains `RequestLoginCode` and `VerifyLoginCode`, the port `LoginCodeRepository` (Ecto adapter over `accounts.login_codes`), `RequestLimit` (the 3 per e-mail / 10 per IP and hour window, now shared with the recovery) and `User.sign_in_by_code/1`, which records `accounts.user.code_login.v1` (user id only). The six-digit secret is shared with the OAuth PIN (`Tejente.Accounts.Shared.Domain.SixDigitCode`; the PIN keeps its API). The code is stored only as a salted PBKDF2 hash, lives 10 minutes, allows 5 attempts taken atomically before it is looked at and is spent once; the limit of AUTH18 (`LoginPolicy`) is shared, and an account with a temporary password enters through the restricted session of AUTH12. The web (`LoginCodeController`, `Mail.LoginCodeMail`) sends the mail after the use case returned and outside the request (`Mail.deliver_later/1`, `Task.Supervisor` `TejenteWeb.MailTasks`) and answers `404` on `/log-in/code*` when no mail is configured. Migration (expand): new table `login_codes`. No MCP change.

Onboarding of the instance, confirmed e-mail (ON37, ON38, ADR-114): `accounts` -> `users` gains `RequestEmailCode` and `VerifyEmailCode`, the port `EmailCodeRepository` (Ecto adapter over `accounts.email_codes`, apart from `login_codes`). No event. `tejente_web` sends the code and the test mail of the system check (ON39) after the use case, outside any transaction.

Redesign F7d, Agentes tab (AG1-AG6): `accounts` gains `ListNetworkApiKeys` / `RevokeNetworkApiKey` (`api_keys`, permission `accounts.api_key.manage_network`) and `ListNetworkConnections` / `RevokeNetworkConnection` (`oauth`, new `Tejente.Accounts.OAuth.Permissions`, `accounts.connection.manage_network`); both permissions are given by the web, after `AccountAdminRole` confirms the admin on each call (`AgentsAdmin`), and no role or key carries them: both are `internal` permissions (not delegable) and each has an index on `network_id`. `networks` keeps `memberships.joined_at` (stamped by the database; `nil` for older members), shown by `ListMembers` to the admin as "Miembro desde" for a person and never for an agent. A key or connection of another network is `not_found`. A revocation by an admin publishes `accounts.agent.revoked_by_admin.v1` (kind, agent id, owner id, network id, revoked by; ids only). `AdminHub.AgentsTab` (`?tab=agents`) composes the owner names from `ListDirectory`. No migrations, no MCP changes.

### Skill library (ADR-058; plan `plans/2026-12-17-skill-library.md`)
| Term | Context | Meaning |
|---|---|---|
| Skill | knowledge | A named package of instructions and scripts an agent loads, in one area (module `skills`); its owner is the owner of the area |
| System skill | knowledge | The one skill of a network with no area (kind `system`, ADR-083): every member sees it, only network admins govern it, its versions keep their text and are born approved; `publish` cannot reach it |
| Skill version | knowledge | One semantic version of a skill, with notes, a package in custody (sha256), a channel (`stable` or `beta`) and a state `pending` → `approved` or `rejected`, an approved one later `retired`; `decide` approves or rejects, `retire` retires. Only an approved one is offered |
| Review download | knowledge | `skill get` of a pending version: gives the package to its publisher and to who can approve in the area, and is recorded in the history |
| Level, audience | knowledge | `optional` / `recommended` / `required` and who the skill is for; defined by the owner of the area (also when approving). `recommended` and `required` are followed with notices (`skill_follow`), never imposed |
| Agent, install | knowledge | An agent is the member plus its key; `SkillInstall` is what it carries of a skill (`report`), apart from what `install` delivered and from a trial |
| Behind, missing | knowledge | An agent is behind when it carries less than its channel offers or a retired version; a person is missing when none of their agents carries the skill |
| Update handoff | knowledge | The handoff anchored to the skill (`skillId`) that approving a version sends to each agent on an older one, as the system (SK32): no hourly limit, cannot be answered; a request to weigh |
| Archived skill | knowledge | A whole skill put away by the owner (`archive`) and brought back by `reactivate`: not offered, followed or notified while archived; versions, history and what agents carry stay |
| Deadline | knowledge | The day, set by the owner when approving a version of a **required** skill, by which agents should carry it; it points and warns, never blocks |
| Compatibility, agent profile | knowledge | What a version is for (`agents`, `requires`) and what an agent says it is and has (`AgentProfile`: `kind`, `has`); a version an agent cannot take is not offered to it and does not make it late |
| Entities panel | web | `/n/:network/entities` (`EntitiesLive`): the tree area → type → entities, the search, the card, the forms, the types of the owner, where the connection of a system is set (ADR-144) and the deletion with its tombstone; it only shows what the use cases answer |
| Forms pages | web | `/n/:network/forms/:id` (`FormFillLive`) fills in a published form and `/n/:network/forms` (`FormsLive`) lists them and handles the bag, over the reads `Open`, `Overview` and `Desk` and the use cases of the tool (ADR-151); `/n/:network/submissions/:id` (`SubmissionLive`) reads one, and the pages of a work and of a case show its highlighted fields (ADR-152) |
| Open link of a form | web | `/f` (`OpenFormController`, `OpenFormBody`), for who has no account, over `Forms.Application.OpenByLink` and `SubmitByLink`: it reads one published form and writes one submission (ADR-153) |
| Submission to case | knowledge | `Forms.Domain.CaseOpener`, served by `Cases.Application.FromForm`: the network opens the case of a stored submission, in its own transaction; `Forms.Application.Beside` is the one place that says who reads its data beside the case and its works (ADR-152) |
| Skills panel | web | `/n/:network/skills` (`SkillsLive`, over the read `Panel`): the control room of the library; who decides sees who carries what and who is late, the rest only the catalog |

Events (domain events of the stream `skill:<id>`, no cross-context subscriber): `SkillVersionPublished`, `SkillVersionApproved` (with the channel), `SkillVersionRejected`, `SkillVersionDownloaded`, `SkillVersionRetired`, `SkillInstalled`, `SkillTrialReported`, `SkillArchived`, `SkillReactivated` and `SkillFollowUp` (the background process `skill_follow`).

I18N 1/4 (SPRINT-017, ADR-059): `accounts` → `users` gains `locale` (nullable column, migration `20261217180000`, expand): `UserRepository.set_locale/2` and `locale/1`, a read model outside the `User` aggregate; use cases `ChangeLocale` (only the actor's own account) and `FindLocale` (a user reads their own). The web gains `TejenteWeb.Locale` (plug in `:browser` after `fetch_current_actor`, and `on_mount {Locale, :default}` in every `live_session`: user, session, `Accept-Language`, default), `TejenteWeb.Format` (`date`, `datetime`, `number`) and the language selector of `SettingsLive`; `mix gettext.check` runs in CI and `scripts/verify.sh`. No events, no MCP changes (what agents read stays in English).

I18N 2/4 (SPRINT-018): `accounts` → `users` gains the use case `FindLocaleByEmail` (only the system actor asks: the web edge, to write a mail in the language the account chose). No events, no schema. The web translates the public screens, `OAuth.Pages`, the mails (`Mail.in_locale/2`, `Mail.recipient_locale/2`; domain `mail`) and the refusals for people (domain `errors`); `FallbackController` keeps the API JSON in English.

### Entities (ADR-060; plan `plans/2026-12-17-entities.md`)
| Term | Context | Meaning |
|---|---|---|
| Entity | knowledge | A light thing knowledge hangs on (a client, a project, a system, a person, a document), in one area, with a name, aliases and an optional external identifier; it keeps the minimum and never personal or changing data (module `entities`) |
| Entity type | knowledge | A name and a kind (`generic`, `system`, `person`, `document`) declared by the owner of an area; not inherited by sub-areas; not retired while it has entities |
| External identifier | knowledge | The id of the entity in its own system (a CRM, an ERP); unique per area and type |
| System entity | knowledge | An entity of a type of kind `system`; it has no fields of its own: its connection is an external system of Settings (ADR-144), not linked to the entity |
| Entity link | knowledge | What hangs on an entity: a claim, a work or a gap, by its id (`entity_links`). The same pair is one link. A reader sees only the links to what they see, in the card and in its history |
| Similar entity | knowledge | An entity of the same area and type whose name or alias is, word by word, the same as or inside the new one's (an abbreviation of 3 letters or more counts); a warning at creation, never a refusal and never a model |
| Entity merge | knowledge | Two entities of the same area and type that are one thing: the survivor keeps the aliases (and the name of the absorbed one), the links and the history of both; the absorbed id stays as a redirection. Only the owner of the area or a network administrator; there is no split |
| Entity catalog | knowledge | The areas the actor sees with the types they declare and how many entities each has (`whoami` → `entities`, `list_areas` → `entityTypes`); what the actor does not see is not there, not even as a zero |
| Entity tombstone | knowledge | What stays of an entity deleted for data protection: id, type, area, who, when, reason and counts, no data; `get` answers `gone` with it |
| Purge | knowledge | The deletion of every text derived from a deleted entity and its exclusive claims, in the same transaction, table by table (`EntityPurge`); events are neutralized, not deleted |
| Entity notice | knowledge | `search` adds `entities` (at most 3, with what hangs on each) when the question names an entity the actor sees by name, alias or external identifier; it is never a result and changes neither `outcome` nor the gaps |

### Pointers (ADR-061; plan `plans/2026-12-17-pointers.md`)

| Term | Context | Meaning |
|---|---|---|
| Pointer | knowledge | An arrow from an area to an entity (its destination) with a description of what lives there and the instructions an agent follows to reach it (module `pointers`). It is **proposed** by whoever writes and **approved** by the owner of the area with `decide`; not to be confused with the claim type `pointer` (ADR-040), which keeps working |
| Pointer revision | knowledge | One version of the instructions of a pointer (`mcp`, `locator`, `tool`, `params`, `skill`, `procedure`, `access_note`, `contact`), `pending`, `approved` or `rejected`; the last approved one rules, and only one is pending at a time |
| Destination | knowledge | The entity a pointer points at; its kind says which instructions are needed (system: `mcp` and `tool`; external person: `contact` and `skill` or `procedure`; …). If the reader cannot see it, the pointer does not exist for them |
| Personal data (pointer) | knowledge | The `contact` of an external person in a revision: the one field outside the detector of forbidden data, marked wherever it is shown |
| Pointer link | knowledge | A claim or an entity hung on a pointer, with its **note of use**: how that one uses it. Answers carry the claim (the criterion) and the pointer (where the live data is) |
| Suggested pointer | knowledge | A pointer that fits the text of a claim being proposed, by meaning (embeddings); only suggested, the owner of its area links it |
| Health (pointer) | knowledge | Whether an active pointer resolves: `ok`, `broken` (someone said so, with a reason) or `stale` (not verified in the days of the network). A broken or stale one is told to the owner of the area and, unanswered, becomes a gap |

### Workflows (ADR-080)

| Term | Context | Meaning |
|---|---|---|
| Workflow | knowledge | The template of the phases an area follows (module `workflows`), one per area. It chains plain works and does not replace them. `proposed`, `active`, `rejected` or `archived` |
| Workflow version | knowledge | One state of the whole template, `pending`, `approved` or `rejected` by the owner of the area with `decide` (`wfv_…`); the highest approved one rules and only one is pending at a time |
| Phase | knowledge | A step of a workflow: name, responsible, what it asks to close, template of the work, next phase or yes/no branch, expected time, blocked exit and `requires_approval` |
| Responsible | knowledge | Who answers a phase: a person, an agent of a person or a role |
| Blocked exit | knowledge | The phase a blocked one goes to; the only edge that may go back to an earlier phase |

### Discoverable permissions (ADR-068; plan `plans/2026-12-17-discoverable-permissions.md`, work `work_84380c3e-…`)

Cut 1 of 3 (SPRINT-032): the level the owner sets, the door in `search`, the directed gap and the door in the area views. No new context, aggregate, event or migration; no new permission.

| Term | Context | Meaning |
|---|---|---|
| Visibility level (owner) | networks | `invisible`, `discoverable` or `open`, set on an area by its owner (a person holding its owner role) or by the admin of the network, with `manage_areas` action `update` and the field `visibility`; a sub-area is never more open than its parent. `Tejente.Networks.Settings.Application.UpdateAreaVisibility` checks who may, applies the rule of SPRINT-029 through `Matrix.visibility_change/4` and records the change |
| Door | knowledge | What an actor who cannot read a `discoverable` area gets: the area, its description, its owner and a fixed notice that there is knowledge about the question and its content is not shown. Pure: `Tejente.Knowledge.Search.Domain.Door`; retrieval restricted to those areas: `Tejente.Knowledge.Search.Application.Doors` (it reuses the vector index and stores nothing). The port `AccessControl` gains `door?/3` |
| Directed gap | knowledge | A gap whose `suggestedArea` is a `discoverable` area the actor cannot read: it is assigned there and reaches the owner like any other gap; the answer only confirms the gap and the area |
| Door area view | knowledge | What `list_areas` answers for a `discoverable` area the actor cannot read: id, parent, level, owner, description when there is one, `visibility: "discoverable"`; no counts, no policy, no content |

Cut 2 (SPRINT-033, ADR-069) is the governed access request, module `access_requests` of `knowledge`:

| Term | Context | Meaning |
|---|---|---|
| Access request | knowledge | `areq_…`: who asks for a door area, for what, at which level (`read` or `propose`) and until when; `pending`, `approved`, `rejected`, `cancelled` or `expired`, with its history. One open per person and area. Decided with `decide` |
| Access grant | knowledge | `agrant_…`: what an approval gives a person in an area and its sub-areas that do not close themselves, until revoked or ended. One more source of the effective level, never above the key |
| Closed sub-area | knowledge / networks | One with a narrower audience or a visibility `invisible` or `discoverable` set by hand: a grant above does not reach it |

Cut 3 (SPRINT-034, ADR-071): **no leak** — what an actor cannot read changes none of the answers it gets (rank, scores, counts, errors, gaps joined, questions of others). `Context.readable_areas/3` is the one place that narrows a retrieval and `Context.unread_areas/2` what the graph reads leave out (not even counted); the battery `mcp/no_leak_test.exs` covers every MCP tool.

Events (internal, ids only): `AccessRequested`, `AccessGranted`, `AccessRejected`, `AccessExpired`, `AccessRevoked` (stream `access:areq_…`, not shown in `history`). Periodic process: `access_expiry`.

Cut 3 (SPRINT-034) is the acceptance of the work.

Admin by MCP, cut 1 (SPRINT-040, ADR-076): the web edge exposes the memberships use cases through the `member` tool (`TejenteWeb.Mcp.Member`: the directory of `ListDirectory` for any member, the administration view for an admin) and `role assign`/`unassign` (`GrantRole`/`RevokeRole`). The earlier member tools are gone. `ListMembers` also returns `role_until`. No new context, event or migration.

Following a workflow by e-mail (WF39–WF48, ADR-125): `knowledge` gains the module `follows` → Follow (`Subscribe`,
`ListFollows`, `GetFollow`, `Unsubscribe`, `SendMails`), the ports `FollowStore` and `FollowMailer`, the tables
`workflow_follows` and `workflow_mail` and the scheduler process `workflow_mails`. `Context.emit` queues, in the
transaction of the event, a row for each subscription that asked for it; no context subscribes to anything new and no
contract changes. The web composes the mail (`WorkflowMailer`, `Mail.WorkflowMail`) with the address and language
of `accounts`.

Own templates and leaving from the mail (WF49–WF54, ADR-125): `follows` gains `Template` (pure), `PeekStop` and
`Stop` (no actor: the signed link of the mail), the table `workflow_mail_log`, and the web the public page
`/unsubscribe`.

Mail of a network (ML5–ML7, ADR-118): `networks` → `settings` gains the aggregate `MailSettings` (one per network), the ports `MailSettingsRepository` and `MailSecretCipher`, and the use cases `GetNetworkMail`, `SaveNetworkMail`, `RemoveNetworkMail` (the network's admin, by membership) and `LoadNetworkMail`, `RecordNetworkMailDelivery` (system actor, for the web). Schema `networks.mail_settings`, purged by `DeleteNetwork`, not exported. No event: the web reads it before each message.

Mail of the account (ML8–ML10, ADR-118): `networks` → `settings` gains the query `AnyNetworkMail` (system actor). The web composes the choice in `Mail.AccountMail`, the one place that asks `accounts` (`FindUserIdByEmail`, `CheckPlatformAccount`) and `networks` (`ListMyNetworks`) before sending; neither context calls the other.

AI key of a network (AIK1–AIK6, ADR-120): `networks` → `settings` gains the aggregate `AiKey` (one per network), the ports `AiKeyRepository` and `AiKeyCipher`, and the use cases `GetNetworkAiKey`, `SaveNetworkAiKey`, `RemoveNetworkAiKey` (the network's admin, by membership), `RequireNetworkAiKey` (the instance admin) and `LoadNetworkAiKey`, `RecordNetworkAiKeyResult` (system actor). Schema `networks.ai_keys`, purged by `DeleteNetwork`, not exported; `networks.networks` gains `own_ai_key_required`. `knowledge` receives the key and gives back its result through two functions of its configuration (`TejenteWeb.NetworkAiKey`), so neither context depends on the other. No event: it is read before each AI call. `knowledge.ai_usage_log` gains `key_source`.

AI credit of a network (AIK7–AIK11, ADR-128): `networks` → `settings` gains the value `AiCredit` (one per network), the port `AiCreditRepository` and the table `networks.network_ai_credits`, purged by `DeleteNetwork`, not exported; `Registration` gains `ai_monthly_cap_usd`. `LoadNetworkAiKey` also answers `{:credit, …}`, which `TejenteWeb.NetworkAiKey` hands to `knowledge` as it does the key. `knowledge.ai_usage_log` gains `ai_credit`, and the new table `knowledge.ai_credit_months` is the spend of the instance by UTC month, with no network; the port `AiUsage` reads both and `OpenRouter` stops the calls. `AiStopped` (`shared` domain) names the errors that reach the caller and that an import waits for. No event.

Open registration (OR1–OR9, ADR-121): `networks` → `networks` gains `Registration` (one per instance), the ports `RegistrationRepository` and `RegistrationConditions` (mail and legal texts, implemented by `TejenteWeb.OpenRegistration`) and the use cases `GetRegistration`, `ChangeRegistration` (the instance admin), `CheckRegistration` (anybody) and `OpenNetwork` (a signed-in person). Table `networks.registration`; `networks.networks` gains `origin` and `opened_by`. `accounts` gives `RequestEmailCode` an answer for a visitor. The web composes both: the account is created by one context and the network by the other, in two requests. No new event.

AI payment of open registration (OR16–OR18, ADR-128): `Registration` gains `ai_payment` and `ai_credit_usd` (columns of `networks.registration`, expand), and `networks` → `networks` the port `AiSpend` (adapter `TejenteWeb.OpenRegistration`, over `Knowledge.Shared.Application.AiCosts.credit_month_spent/1`) and the use case `GetAiPayment` (anybody). `OpenNetwork` stores the credit (`AiCreditRepository`) instead of the key in `instance_credit`. No new event.

AI credit on the screens (OR19–OR21, ADR-128): `GetNetworkAiKey` and `ListNetworks` answer the terms of a credit (amount, date of grant, cap); the port `AiUsage` gains `credits_spent/2`, and `knowledge` → `shared` the pure rule `AiCredit`, used by `OpenRouter` and, through `AiCosts`, by the screens. `TejenteWeb.AiCredit` joins both and is the one place that works out the state. No table nor event.

Storage of those networks (OR10, OR11, ADR-121): `knowledge` → `shared` gains the port `StorageLedger` (`EctoStorageLedger`, tenant table `knowledge.storage_ledger`) and `Shared.Application.Storage`, which every write to the vault goes through; `documents` gains `GetStorage`. The limit is `storage_mb` of `networks.registration`, read by `GetStorageLimit` (system actor) and handed to `knowledge` by configuration (`TejenteWeb.OpenRegistration.storage_limit/1`), as the AI key of a network is. No new event.

End of those networks (OR12–OR15, ADR-121): `networks` → `networks` gains the aggregate `Expiry` (table `networks.network_expiries`), the ports `ExpiryRepository` and `ExpiryNotifier` (implemented by `TejenteWeb.ExpiryNotifier`: the addresses are of `accounts`, the mail of the instance), the use cases `ExpireNetworks` (run by `NetworkExpiryTicker`), `SetExpiry`, `GetExpiry` and `GetLifetime`, and the event `networks.network.expired.v1` (`network_id`, `opened_by`), next to `networks.network.deleted.v1`. `accounts` subscribes to it (`NetworkExpiredSubscriber`) and runs `DeleteAccount`, which asks for the other networks through `NetworkMemberships` and publishes `accounts.user.deleted.v1`.

Menu of the instance (WB21–WB23, ADR-117): `networks` gains `SummarizeNetworks` (status and whether there is an administrator, per network) over the new `MembershipRepository.networks_with_admin/0`. No event. `tejente_web` composes it with `AiCosts.report`, `EventBus.Admin.stats` and the mail configuration (`InstanceOverview`), and keeps the last system check of each sign-in in memory.

Legal texts of the instance (LT1–LT10, ADR-122): `accounts` gains the module `LegalTexts`, with the value `Publication` (only added, numbered), the port `PublicationRepository` (in-memory and Ecto adapters under one contract) and the use cases `CurrentPublication` (anybody), `ListPublications`, `ReadPublication` and `PublishLegalTexts` (`accounts.legal_texts.manage`, a person only). Table `accounts.legal_publications`; migration (expand). The default texts are files of the web (`priv/legal/`), which shows them and the publications (`TejenteWeb.Legal`); `RegistrationConditions` answers `:legal` from there. `TEJENTE_LEGAL_DIR` is gone. No event or MCP change.

Their acceptance (LT11–LT18, ADR-122): `LegalTexts` gains the value `Acceptance`, the ports `AcceptanceRepository` (in-memory and Ecto adapters under one contract; table `accounts.legal_acceptances`, migration expand, deleted with the user) and `PlatformRoles` (answered by `Users`), and the use cases `AcceptLegalTexts`, `PendingAcceptance`, `LastAcceptance` and `CountAcceptances`. `Users` gains the port `LegalAcceptances`, implemented by `LegalTexts`, so that `RegisterUser` writes the account and its acceptance in one transaction. The web carries what each form showed (`TejenteWeb.LegalAcceptance`), shows the notice in the layouts and takes `POST /legal/accept`. No event or MCP change.

SPRINT-141, undo an archive or a rejection (DE21–DE33, WB24, ADR-135): no new context, aggregate or migration.
`decide` takes `undo` (`Claims.Application.Undo`; `Claim.unarchive`, `Claim.unreject`). New events
`ClaimArchiveUndone` (reason, undoes, state) and `ClaimRejectionUndone` (reason, undoes), stream `claim:<id>`;
`ClaimArchived` and `ClaimRejected` carry `previous`. Both new events are read by the history, the activity and
the pending trays that follow a decision; only `ClaimArchiveUndone` is in the MCP change feed, and neither sends
generic notices to followers (they get a rectification). Port additions: `AreaGuideStore.remove_examples/3`,
`OutboxStore.of_events/2`.

Notices to external systems (XN1–XN13, ADR-142): a version of a workflow names the systems it tells
(`workflow_versions.notifies`). `Context.emit` queues, in the transaction of the event, a row for each system
that asked for that event of a case; the scheduler process `external_notices` composes the case when it sends
it, from the areas the system is allowed, reading the stores of `cases`, `work`, `entities`, `claims`,
`pointers`, `gaps` and `documents`. No context subscribes to anything new and no contract changes.

A phase done by an external system (XP1–XP16, ADR-143): a phase's responsible may be a system
(`workflow_versions.systems`), and its work is held by it (`work_items.system`). `cases` and `case-upgrade`
queue the notice of the phase through `NoticeQueue`; `external_systems` composes it with the links and the
signed code (port `PhaseSigner`), starts the work when it is delivered and takes the answers (`Answer`), running
`work`, `cases` and `handoffs` with the system as who did it, never as a member or the system actor. The web
takes them at `PUT /external/phase/{note,close,block}` (`ExternalPhasePlug`). `workflow case-resend` is
`ExternalSystems.Application.Reissue`. No context subscribes to anything new and no contract changes.

Reads at once (PF15–PF18). Port additions: `DisputeStore.find_open_involving_any/2`,
`PointerStore.revisions_of/2` and the `destinations` filter of `PointerStore.list/2`. No context subscribes to
anything new and no contract changes.

Indexed lists (PF19–PF22, ADR-146). No port changes: the Ecto adapters of `handoffs` and `work` read columns and
`work_claims` that triggers keep, and a migration fills the old rows. No context subscribes
to anything new and no contract changes.

Words of the search (PF42–PF44, ADR-147). No port changes: the Ecto adapter of the search by words reads
`lexical_words`, which a trigger of `lexical_index` keeps, and a migration fills the old rows. Those it cannot
write are listed in `lexical_words_pending`, and the same adapter reads them from `lexical_index`. No context
subscribes to anything new and no contract changes.

The package of a network (SPRINT-179, ADR-156): `shared` gains `Tejente.Shared.NetworkPackage` (manifest, streaming
zip writer, hostile-input reader and the `Table` classification), and `knowledge` and `networks` each declare
`PackageTables` for their own tables in `shared/infrastructure`. No new context, aggregate, event or table.

The export of a whole network (SPRINT-180, ADR-157): `knowledge` gains the module `exports` (port `ExportStore`,
table `knowledge.network_exports`; ports `PackageRows`, `NetworkSource`, `ExportNotifier`) and the process
`ExportWorker`; `networks` gains the read `ReadPackageRows` (port `PackageRows`) and depends on
`knowledge_contracts` for the event. The web composes `NetworkSource` (rows of `networks`, e-mails of `accounts`),
`ExportNotifier` (mail) and the download route.

The import of a whole network (SPRINT-181, ADR-158): `knowledge` gains the module `imports` (port `ImportData`) and
the status `importing` of its projection; `networks` gains the import jobs (`network_imports`, ports
`NetworkImportStore` and `ImportRows`) and the members who wait (`awaiting_members`). `shared` gains
`NetworkPackage.Lines`. The web composes the whole (`TejenteWeb.NetworkImports` and its runner): contexts do not
call each other, and no event is added.

Passwords and formats of the package (SPRINT-183, ADR-160, ADR-161): `knowledge` gains the port `PackageSeal`
(adapter `ProtectedPackage`), which the web also uses to open an import, and the value `PackagePassword`;
`shared` gains `NetworkPackage.Formats` and `NetworkPackage.Converter`. One column in `network_exports` and one in
`network_imports`. No new context, aggregate, event or table.

The screens of both, and who waits (SPRINT-182, ADR-159): `networks` → `memberships` gains `ListAwaiting`,
`InviteAwaiting`, `ChangeAwaitingEmail` and `DiscardAwaiting` (which publishes `MemberRemoved`), with the admin log
events `member.awaiting_changed` and `member.awaiting_discarded`; `knowledge` → `external_systems` gains the read
`Waiting`, which depends on `Workflows.Domain`. No new table or event.

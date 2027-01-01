# Tejente — Hexagonal DDD umbrella (Elixir + Phoenix LiveView)

Built with the `elixir-hexagonal-ddd` skill. Requirements live in `docs/SPEC.md` (R-ids), indexed by
`docs/SPEC_INDEX.md`;
contexts and events in `docs/CONTEXT_MAP.md`; glossary in `docs/GLOSSARY.md`; decisions in
`docs/DECISIONS.md`; approved plans in `docs/plans/`.
Phoenix-specific guidelines: `AGENTS.md`.

## Layout

| App | Role | May depend on |
|---|---|---|
| `shared` | Pure kernel: value objects, behaviours (UseCase, DomainEvent, EventSubscriber, EventBus, Transaction, Clock), `Actor` / `Authorization` / `Permissions`; also the format of the network package, file IO included (ADR-156) | nothing |
| `event_bus` | Transactional outbox library on Postgres (per-context repo) + OTP consumers | shared, ecto_sql, postgrex |
| `<ctx>_contracts` | Public events / DTOs of a context | shared |
| `<ctx>` | Bounded context (`<module>/{domain,application,infrastructure}`) with own Repo + Outbox | shared, any `*_contracts`, event_bus — never another context |
| `tejente_web` | Phoenix LiveView + JSON API, composition of contexts | contexts' `Application` boundaries, contracts, event_bus |

Inside each context, `boundary` enforces: Domain -> Shared/Contracts only (strict, no Ecto);
Application -> its Domain; Infrastructure -> its Application/Domain + Ecto + EventBus.

## Rules
- No message broker: outbox tables + OTP processes. Events are written in the same transaction as the aggregate.
- Cross-context communication only through `*_contracts` events. Subscriptions are wired in `config/config.exs`.
- Aggregates are pure: `create/n` and mutators return `{aggregate, events}`.
- Use cases: `run(input, deps \\ deps())`; tests inject in-memory adapters.
- Subscribers are idempotent (at-least-once delivery) and pass `actor: Tejente.Shared.Actor.system()`.
- Authorization: `networks` and `accounts` command use cases start with
  `Tejente.Shared.Authorization.authorize(input[:actor], @permission)`. `knowledge` commands are authorized at the
  delivery edge (`TejenteWeb.Net`, `Mcp.ToolKit`) against the `knowledge.*` capabilities; their use
  cases keep the domain rules (visibility, ownership, delegations). Every authenticated user holds the
  knowledge capabilities implicitly (`config :tejente_accounts, Tejente.Accounts.Authorization, implicit_permissions`), an
  API key is scoped to one network and carries a subset, and permissions (`<ctx>.<aggregate>.<verb>`) are
  declared in the module's `Application.Permissions` and listed in `config :tejente_shared, Tejente.Shared.Permissions`
  (ADR-034). Ownership rules live in the aggregate. Contexts never call the identity context: the web
  builds the `Tejente.Shared.Actor` (`hex_gen.exs auth` adds the `accounts` context: users, sessions, roles, API keys).
- UI: light theme only.
- No leak (ADR-071): a new MCP tool, action or argument that returns or takes data of an area is added to
  `calls/1` of `apps/tejente_web/test/support/no_leak_world.ex`; `mcp/no_leak_test.exs` compares
  networks that differ only in what the actor cannot read, and fails when a tool of the server is missing.
- Database: Postgres + pgvector via `docker compose up -d db` (project `tejente`, port 5436). One SQL schema per context.
- Plan functional requests first with the skill (`references/10-planning.md`): plan in
  `docs/plans/`, R-ids in `docs/SPEC.md`, `docs/CONTEXT_MAP.md` updated; implement after approval.
- Zero-downtime migrations: expand now, contract (`# contract:`) in a later release; never edit
  an applied migration (`priv/repo/migrations.lock`); freeze event payloads in `test/fixtures/events/`.
- Keep the `# hex:<marker>` comments: the skill's generators insert lines next to them.

## Development rules
1. The reference is this project: its tests, `docs/SPEC.md` and `docs/DECISIONS.md`. When a test and an ADR
   disagree, stop and ask.
2. Propose the list of files to create or change and wait for "si".
3. Test first: the test description is prefixed by its requirement id
   (`test "PR1 publishes directly in an open area and indexes the claim"`), see it fail, then code.
4. Code, names, comments and docs in English (ADR-003). Talk to the user in Spanish.
5. Do not change domain behaviour without asking first. The planned additions are multi-tenancy (ADR-031) and
   identity (ADR-032).
6. Every store call and every use case carries `network_id` through `Context` (ADR-031).
7. No external call (LLM, embedder, vault, notifier, fetcher) while a transaction holds locks.
8. Prompt text is pinned byte for byte by `apps/tejente_knowledge/test/fixtures/prompts.json`.
9. Done = `scripts/verify.sh` green, real output reported.

## Session protocol
1. Read this file and `docs/SPEC_INDEX.md`, then only the sections of `docs/SPEC.md` your task touches
   (not the whole file).
2. Propose the file list; wait for "si".
3. Tests → red → code → green → commit.
4. End: run the checks, report real output, update `docs/`, give the next step.

## Commands (umbrella root)

    mix format --check-formatted
    mix compile --force --warnings-as-errors
    mix credo --strict
    mix test                       # add --include outbox_e2e for the non-sandbox suite
    MIX_ENV=test mix ddd.check_migrations   # migrations/schema drift/event payloads (--lock after review)
    scripts/verify_boundaries.sh   # or scripts/verify.sh for everything

Nothing is done until these pass and their real output is reported.

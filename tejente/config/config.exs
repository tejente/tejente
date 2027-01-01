# This file is responsible for configuring your umbrella
# and **all applications** and their dependencies with the
# help of the Config module.
#
# Note that all applications in your umbrella share the
# same configuration and dependencies, which is why they
# all use the same configuration file. If you want different
# configurations or dependencies per app, it is best to
# move said applications out of the umbrella.
import Config

# --- Bounded contexts (one Repo per context, own migration table) -----------
config :tejente_accounts, ecto_repos: [Tejente.Accounts.Shared.Infrastructure.Repo]

# OAuth server of the MCP (request 12): Boruta on the accounts repo.
config :boruta, Boruta.Oauth,
  repo: Tejente.Accounts.Shared.Infrastructure.Repo,
  contexts: [resource_owners: Tejente.Accounts.OAuth.ResourceOwners],
  issuer: "tejente",
  max_ttl: [
    authorization_code: 60,
    access_token: 60 * 60,
    id_token: 60 * 60,
    refresh_token: 60 * 60 * 24 * 30
  ]

config :tejente_accounts, Tejente.Accounts.Shared.Infrastructure.Repo,
  migration_source: "accounts_schema_migrations"

config :tejente_knowledge, ecto_repos: [Tejente.Knowledge.Shared.Infrastructure.Repo]

# Periodic processes (ADR-033). Off until the composition root (C1/C2) names `deps: {m, f}`
# (`m.f(network_id)` builds the `Deps` of a network); intervals in milliseconds, 0 = off.
config :tejente_knowledge, Tejente.Knowledge.Infrastructure.Scheduler,
  processes: [
    deliver_notices: [interval: 0],
    expire_claims: [interval: 0],
    escalate_disputes: [interval: 0],
    purge_subscriptions: [interval: 0],
    run_imports: [interval: 0],
    index_claim_aliases: [interval: 0],
    expire_documents: [interval: 0],
    expire_handoffs: [interval: 0],
    work_overdue: [interval: 0],
    work_dependencies: [interval: 0],
    case_overdue: [interval: 0],
    skill_follow: [interval: 0],
    pointer_health: [interval: 0],
    access_expiry: [interval: 0],
    pending_verify: [interval: 0],
    expire_secrets: [interval: 0],
    workflow_mails: [interval: 0],
    external_notices: [interval: 0],
    form_spam: [interval: 0]
  ]

# The exports of whole networks (ADR-157). Off until `runtime.exs` gives it the interval of the other jobs.
config :tejente_knowledge, Tejente.Knowledge.Infrastructure.ExportWorker,
  interval: 0,
  deps: {TejenteWeb.Composition, :scheduled_deps}

# The processes that keep the trays of `pending` up to date (ADR-073).
config :tejente_knowledge, Tejente.Knowledge.Infrastructure.PendingTrays,
  start: true,
  deps: {TejenteWeb.Composition, :scheduled_deps}

# The web refreshes the screens of a network when it has new events (WB2).
config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.EventNotifier,
  on_event: {TejenteWeb.PubSubRelay, :network_changed}

# Encrypts the signing secrets of webhook subscriptions at rest (32 bytes, base64); replaced in
# production (runtime.exs).
config :tejente_knowledge,
  event_secret_key: Base.encode64(binary_part(String.duplicate("dev-event-key-", 3), 0, 32))

# Encrypts the secrets of the mail of the networks at rest (ML5; 32 bytes, base64); replaced in production.
config :tejente_networks, Tejente.Networks.Settings.Infrastructure.NetworkMailCipher,
  key: Base.encode64(binary_part(String.duplicate("dev-mail-key-", 3), 0, 32))

# Encrypts the OpenRouter keys of the networks at rest (AIK1; 32 bytes, base64); replaced in production.
config :tejente_networks, Tejente.Networks.Settings.Infrastructure.NetworkAiKeyCipher,
  key: Base.encode64(binary_part(String.duplicate("dev-ai-key-", 3), 0, 32))

config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.Repo,
  migration_source: "knowledge_schema_migrations"

# Size of the embedding vectors: fixed for the life of the database (one model per instance,
# ADR-019). An HNSW index accepts at most 2000.
config :tejente_knowledge, embedding_dimensions: 1536

# AI metering (ADR-048): where the cost report reads from and the time zone of its days and months.
# An infrastructure module named from config, so the application layer never references it.
config :tejente_knowledge,
  ai_costs_repository: Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog,
  report_time_zone: "Europe/Madrid"

config :elixir, :time_zone_database, Tzdata.TimeZoneDatabase

# What a request must never write to a log (OA9): the PIN, everything that trades for a token and every secret.
# A key is hidden when it contains one of these.
config :phoenix,
  filter_parameters: [
    "password",
    "secret",
    "client_assertion",
    "pin",
    # XS11: the address of an external system may hold a key
    "address",
    # FM19 (ADR-150): what a member sends through a form is the `data` argument of the MCP call
    "data",
    "token",
    "code",
    "code_verifier",
    "refresh_token",
    "access_token",
    "grant",
    "req",
    "_csrf_token"
  ]

config :tejente_networks, ecto_repos: [Tejente.Networks.Shared.Infrastructure.Repo]

config :tejente_networks, Tejente.Networks.Shared.Infrastructure.Repo,
  migration_source: "networks_schema_migrations"

# hex:repos

# --- Use case ports (resolved at runtime by Tejente.Shared.Deps) ----------------------
config :tejente_accounts, Tejente.Accounts.Users,
  repository: Tejente.Accounts.Users.Infrastructure.Persistence.EctoUserRepository,
  session_tokens: Tejente.Accounts.Users.Infrastructure.Persistence.EctoSessionTokenRepository,
  password_hasher: Tejente.Accounts.Users.Infrastructure.Pbkdf2PasswordHasher,
  password_generator: Tejente.Accounts.Users.Infrastructure.WordPasswordGenerator,
  login_throttle: Tejente.Accounts.Users.Infrastructure.LoginThrottle,
  recovery_requests: Tejente.Accounts.Users.Infrastructure.Persistence.EctoRecoveryRequestLog,
  login_codes: Tejente.Accounts.Users.Infrastructure.Persistence.EctoLoginCodeRepository,
  email_codes: Tejente.Accounts.Users.Infrastructure.Persistence.EctoEmailCodeRepository,
  account_lock: Tejente.Accounts.Users.Infrastructure.EctoAccountLock,
  network_memberships: TejenteWeb.NetworkMemberships,
  connections: Tejente.Accounts.OAuth.AccountConnections,
  acceptances: Tejente.Accounts.LegalTexts.Infrastructure.RegistrationAcceptances,
  event_bus: Tejente.Accounts.Shared.Infrastructure.Outbox,
  transaction: Tejente.Accounts.Shared.Infrastructure.Transaction,
  clock: Tejente.Shared.Clock

config :tejente_accounts, Tejente.Accounts.LegalTexts,
  repository: Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoPublicationRepository,
  acceptances: Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoAcceptanceRepository,
  platform_roles: Tejente.Accounts.Users.Application.Roles,
  clock: Tejente.Shared.Clock

config :tejente_accounts, Tejente.Accounts.ApiKeys,
  repository: Tejente.Accounts.ApiKeys.Infrastructure.Persistence.EctoApiKeyRepository,
  users: Tejente.Accounts.Users.Infrastructure.Persistence.EctoUserRepository,
  event_bus: Tejente.Accounts.Shared.Infrastructure.Outbox,
  transaction: Tejente.Accounts.Shared.Infrastructure.Transaction,
  clock: Tejente.Shared.Clock

# The e-mail + PIN door of the OAuth server (request 12). `members` is named from the web, which knows
# the networks: a module that answers `member?(user_id, network)`.
config :tejente_accounts, Tejente.Accounts.OAuth,
  repository: Tejente.Accounts.OAuth.EctoRepository,
  event_bus: Tejente.Accounts.Shared.Infrastructure.Outbox,
  transaction: Tejente.Accounts.Shared.Infrastructure.Transaction,
  users: Tejente.Accounts.Users.Infrastructure.Persistence.EctoUserRepository,
  members: TejenteWeb.OAuthMembers,
  tokens: Tejente.Accounts.OAuth.BorutaTokens,
  clock: Tejente.Shared.Clock

config :tejente_networks, Tejente.Networks.Networks,
  repository: Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository,
  registration: Tejente.Networks.Networks.Infrastructure.Persistence.EctoRegistrationRepository,
  registration_conditions: TejenteWeb.OpenRegistration,
  ai_spend: TejenteWeb.OpenRegistration,
  expiries: Tejente.Networks.Networks.Infrastructure.Persistence.EctoExpiryRepository,
  expiry_notifier: TejenteWeb.ExpiryNotifier,
  memberships: Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
  invitations: Tejente.Networks.Memberships.Infrastructure.Persistence.EctoInvitationRepository,
  admin_log: Tejente.Networks.AdminLog.Infrastructure.Persistence.EctoAdminLog,
  clock: Tejente.Shared.Clock,
  area_validator: TejenteWeb.AreaConfigValidator,
  account_lock: Tejente.Networks.Memberships.Infrastructure.EctoAccountLock,
  platform_accounts: TejenteWeb.PlatformAccounts,
  settings: Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository,
  mail_settings: Tejente.Networks.Settings.Infrastructure.Persistence.EctoMailSettingsRepository,
  mail_cipher: Tejente.Networks.Settings.Infrastructure.NetworkMailCipher,
  ai_keys: Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiKeyRepository,
  ai_credits: Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiCreditRepository,
  ai_key_cipher: Tejente.Networks.Settings.Infrastructure.NetworkAiKeyCipher,
  roles: Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository,
  package_rows: Tejente.Networks.Networks.Infrastructure.EctoPackageRows,
  imports: Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkImportStore,
  import_rows: Tejente.Networks.Networks.Infrastructure.EctoImportRows,
  event_bus: Tejente.Networks.Shared.Infrastructure.Outbox,
  transaction: Tejente.Networks.Shared.Infrastructure.Transaction

# Periodic sweep that closes role assignments whose until was reached (SPRINT-030). 0 = off.
config :tejente_networks, Tejente.Networks.Memberships.Infrastructure.ExpiryTicker,
  interval: 60_000

# The networks that end on a date: their notices and their deletion (OR13, OR14). 0 = off.
config :tejente_networks, Tejente.Networks.Networks.Infrastructure.NetworkExpiryTicker,
  interval: 300_000

# hex:ports

# --- Authorization (composition root) ----------------------------------------
# Every context module declares the permissions its commands check in a
# `Tejente.Shared.Permissions` module listed here (atoms: no compile-time dependency).
config :tejente_shared, Tejente.Shared.Permissions,
  sources: [
    # hex:permission_sources
    Tejente.Networks.Networks.Application.Permissions,
    Tejente.Networks.Memberships.Application.Permissions,
    Tejente.Networks.Settings.Application.Permissions,
    Tejente.Networks.Roles.Application.Permissions,
    Tejente.Accounts.Users.Application.Permissions,
    Tejente.Accounts.ApiKeys.Application.Permissions,
    Tejente.Accounts.OAuth.Permissions,
    Tejente.Accounts.LegalTexts.Application.Permissions,
    Tejente.Knowledge.Shared.Application.Permissions,
    TejenteWeb.Permissions
  ]

# Roles (owned by Accounts) → permissions declared by the contexts. Validated at boot.
config :tejente_accounts, Tejente.Accounts.Authorization,
  roles: %{
    "admin" => :all,
    "operator" => ~w(ops.outbox.manage),
    # outside every network: manages networks, never reads claims (ADR-031/032)
    "instance_admin" =>
      ~w(networks.network.create networks.network.suspend networks.network.resume networks.network.export networks.network.delete networks.network.list networks.network.import networks.network.require_ai_key networks.registration.manage networks.membership.invite_first_admin accounts.user.find knowledge.ai_cost.read knowledge.ai_cost.manage ops.mail.read accounts.legal_texts.manage)
  },
  # What the web lets an admin of a network put in a custom key of that network with no role that holds it
  # (SS14, ADR-085). Only for capabilities whose use case checks the membership `admin` flag on every call.
  network_admin_permissions: ~w(knowledge.skill.govern),
  # Capabilities every authenticated user holds (ADR-034, ADR-035): the real gate is the
  # network membership plus the domain rules; an API key carries a subset.
  # `networks.*.manage` only let a key try: the membership `admin` flag decides on every call.
  # Keep in sync with the permission modules listed above (a test checks it).
  implicit_permissions: ~w(
    knowledge.access.read
    knowledge.access.write
    knowledge.ai_cost.read_network
    knowledge.area.read
    knowledge.claim.audit
    knowledge.claim.decide
    knowledge.claim.dispute
    knowledge.claim.explore
    knowledge.claim.ingest
    knowledge.claim.propose
    knowledge.claim.read
    knowledge.claim.subscribe
    knowledge.document.read
    knowledge.document.write
    knowledge.entity.read
    knowledge.entity.write
    knowledge.gap.report
    knowledge.handoff.read
    knowledge.handoff.write
    knowledge.graph.link
    knowledge.pending.read
    knowledge.pointer.read
    knowledge.pointer.write
    knowledge.secret.read
    knowledge.secret.write
    knowledge.skill.read
    knowledge.skill.write
    knowledge.work.read
    knowledge.work.write
    knowledge.workflow.read
    knowledge.workflow.write
    networks.area.manage
    networks.member.manage
    networks.member.read
    networks.member.wake
    networks.role.read
    networks.role.write
  ),
  default_roles: [],
  session_validity_days: 14

# hex:authorization

# --- Event bus wiring (composition root) ------------------------------------
# Subscribers are listed as atoms: no compile-time dependency between contexts.
config :tejente_accounts, Tejente.Accounts.Shared.Infrastructure.Outbox,
  subscribers: [
    # hex:subscribers:accounts
    Tejente.Networks.AdminLog.Infrastructure.AccountsSubscriber
  ]

config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.Outbox,
  subscribers: [
    # hex:subscribers:knowledge
    Tejente.Networks.Settings.Infrastructure.AreaRetirementAnswerSubscriber,
    Tejente.Networks.AdminLog.Infrastructure.KnowledgeSubscriber,
    TejenteWeb.PubSubRelay
  ]

# The core records the area changes of `networks` in the history of the area.
config :tejente_knowledge, Tejente.Knowledge.History.Infrastructure.AreasChangedSubscriber,
  deps: {TejenteWeb.Composition, :scheduled_deps}

# The core answers a network admin's request to retire an area: empty (confirmed) or not (rejected).
config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.AreaRetirementSubscriber,
  deps: {TejenteWeb.Composition, :scheduled_deps}

# The core's subscriber of removed members gets the deps of the network from the composition root.
config :tejente_knowledge, Tejente.Knowledge.Subscriptions.Infrastructure.MemberRemovedSubscriber,
  deps: {TejenteWeb.Composition, :scheduled_deps}

config :tejente_networks, Tejente.Networks.Shared.Infrastructure.Outbox,
  subscribers: [
    # hex:subscribers:networks
    Tejente.Accounts.Users.Infrastructure.NetworkExpiredSubscriber,
    Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber,
    Tejente.Knowledge.Subscriptions.Infrastructure.MemberRemovedSubscriber,
    Tejente.Knowledge.History.Infrastructure.AreasChangedSubscriber,
    Tejente.Knowledge.Shared.Infrastructure.AreaRetirementSubscriber,
    TejenteWeb.RoleExpiredNotifier,
    TejenteWeb.NetworkSkillSubscriber,
    TejenteWeb.PubSubRelay
  ]

# hex:outboxes

config :tejente_event_bus,
  outboxes: [
    # hex:outbox_list
    Tejente.Networks.Shared.Infrastructure.Outbox,
    Tejente.Knowledge.Shared.Infrastructure.Outbox,
    Tejente.Accounts.Shared.Infrastructure.Outbox
  ]

config :tejente_web, generators: [context_app: false]

# I18N3: the languages of the UI. Adding one is its folder in priv/gettext/ plus its code here.
config :tejente_web,
  locales: ["en", "es"],
  default_locale: "en"

# phantom_mcp answers as `text/event-stream` when the client accepts it
config :mime, :types, %{"text/event-stream" => ["sse"]}

# Signs the `requestState` of MCP (not used by our tools yet). Replaced in production
# (runtime.exs); at least 64 bytes.
config :tejente_web,
  mcp_secret_key_base: Base.encode64(String.duplicate("dev-only-mcp-key-", 8))

# Release metadata (SPRINT-047): the build number and the commit are injected by runtime.exs in
# production (BUILD_NUMBER, GIT_COMMIT/GITHUB_SHA); nothing is required to start locally.

# Configures the endpoint
config :tejente_web, TejenteWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: TejenteWeb.ErrorHTML, json: TejenteWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: TejenteWeb.PubSub,
  live_view: [signing_salt: "B/qqsl3t"]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  tejente_web: [
    args:
      ~w(js/app.js js/pickup.js js/paste.js js/unsubscribe.js js/open_form.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../apps/tejente_web/assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  tejente_web: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("../apps/tejente_web", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
for {app, repo} <- [
      # hex:repo_list
      {:tejente_networks, Tejente.Networks.Shared.Infrastructure.Repo},
      {:tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.Repo},
      {:tejente_accounts, Tejente.Accounts.Shared.Infrastructure.Repo},
      {:tejente_event_bus, Tejente.EventBus.TestRepo}
    ] do
  config app, repo,
    username: "postgres",
    password: "postgres",
    hostname: "localhost",
    # another port when two worktrees run their tests at once, each on a server of its own
    port: String.to_integer(System.get_env("TEJENTE_TEST_DB_PORT", "5436")),
    # TEST_DB_SUFFIX separates the partition databases of scripts/verify.sh from the one of `mix test`
    database:
      "tejente_test#{System.get_env("TEST_DB_SUFFIX")}#{System.get_env("MIX_TEST_PARTITION")}",
    pool: Ecto.Adapters.SQL.Sandbox,
    # The tests with real connections outlive the 2 minutes a process may own one: the pool would
    # disconnect it in the middle of a request (`{:error, :rollback}`, `ConnectionError`).
    # `pool_size` is set in runtime.exs from `Tejente.Shared.PoolBudget` (ADR-075): fixed, not by the number
    # of cores, because the MCP tests use real connections, and every process that outlives a request
    # (event stream, webhook delivery) keeps one, so a small machine ran out.
    ownership_timeout: :infinity
end

# Not listed in `ecto_repos`: Ecto collects ecto_repos from dependencies too, so
# every context app would try to create/migrate it. event_bus passes `-r` instead.
# the web's telemetry poller would query outboxes outside the SQL sandbox
config :tejente_event_bus, lag_metrics: false

# PF40: an external call inside a group of reads fails the test that makes it (elsewhere it is only logged)
config :tejente_shared, :external_in_read_group, :raise

config :tejente_event_bus, Tejente.EventBus.TestRepo,
  migration_source: "event_bus_schema_migrations",
  priv: "priv/test_repo"

config :tejente_event_bus, Tejente.EventBus.Test.Outbox,
  subscribers: [
    Tejente.EventBus.Test.RecordingSubscriber,
    Tejente.EventBus.Test.FailingSubscriber,
    Tejente.EventBus.Test.RaisingSubscriber
  ],
  max_attempts: 3,
  backoff_base_ms: 60_000,
  poll_interval_ms: 60_000

# Consumers are not started in tests: use Tejente.EventBus.drain/2 for deterministic delivery.
config :tejente_event_bus, start_consumers: false

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :tejente_web, TejenteWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "00T8hh62NIH90c+IYfgZuxHve76m0VcNKguyZgqzFbh+BJO8o95pQFHS5LOnIkoV",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# fast password hashing in tests only (production: 210_000 iterations)
config :tejente_accounts, Tejente.Accounts.Users.Infrastructure.Pbkdf2PasswordHasher,
  iterations: 1_000

# small vectors keep the Postgres tests fast (enough to tell texts apart)
config :tejente_knowledge, embedding_dimensions: 64

# Persistence adapters read the time from the Clock port of the world (claim snapshots, ADR-011).
config :tejente_knowledge, clock: Tejente.Knowledge.Test.InMemory.Clock

# the webhook tests post to a receiver on the loopback
config :tejente_web, allow_private_webhook_urls: true
config :tejente_web, events_poll_ms: 200
# MC38: how long the streams and webhooks of a network share a load of its configuration (ADR-126)
config :tejente_web, events_config_ms: 100
config :tejente_web, restore_webhooks: false
# SS8: the tests run the boot step themselves
config :tejente_web, ensure_system_skills: false

# I18N2: the screens written before the language existed are tested in Spanish, the language their tests
# assert; a test of the other language sends `accept-language: en` (and the tests of the resolution put
# the default back: `locale_test.exs`).
config :tejente_web, default_locale: "es"
config :tejente_knowledge, start_event_notifier: false

# a low cost for the password of a protected export; one test measures the real one
config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.ProtectedPackage,
  iterations: 1_000,
  min_iterations: 1_000

# the trays of `pending` are brought up to date by the tests themselves
config :tejente_knowledge, Tejente.Knowledge.Infrastructure.PendingTrays, start: false

# role expiry sweep is exercised directly by tests; no background tick in tests
config :tejente_networks, Tejente.Networks.Memberships.Infrastructure.ExpiryTicker, interval: 0

config :tejente_networks, Tejente.Networks.Networks.Infrastructure.NetworkExpiryTicker,
  interval: 0

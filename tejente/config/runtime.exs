import Config

# the pool shares are named by context (`:knowledge`), the apps that hold the repos are not
context = fn app ->
  app |> Atom.to_string() |> String.replace_prefix("tejente_", "") |> String.to_existing_atom()
end

# A variable that is set but empty (`KEY=` in a .env file) counts as not set, so a half-filled file gives the
# clear "is missing" message of the variable and never a confusing failure further on.
env = fn name ->
  case System.get_env(name) do
    nil -> nil
    value -> if String.trim(value) == "", do: nil, else: String.trim(value)
  end
end

int_env = fn
  nil, default ->
    default

  value, default ->
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> default
    end
end

bool_env = fn
  nil, default -> default
  "true", _ -> true
  "false", _ -> false
  _, default -> default
end

inline_env = fn
  nil -> :auto
  "always" -> :always
  "never" -> :never
  _ -> :auto
end

# `TEJENTE_SUGGEST_LINKS` (IN17): off, document or network; anything else keeps the default.
links_env = fn
  "off" -> :off
  "document" -> :document
  "network" -> :network
  _ -> nil
end

float_env = fn
  nil ->
    nil

  value ->
    case Float.parse(value) do
      {x, ""} when x > 0 and x <= 1 -> x
      _ -> nil
    end
end

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

config :tejente_web, TejenteWeb.Endpoint, http: [port: String.to_integer(env.("PORT") || "4000")]

# AUTH17: the folder with the terms and the privacy policy of the instance (`terms.md`, `privacy.md`). Without them
# the legal pages say that the text is pending and registration cannot be opened (OR2).
config :tejente_web, TejenteWeb.Legal, dir: env.("TEJENTE_LEGAL_DIR")

# The OAuth door of the MCP (request 12): off unless networks are listed, comma separated
# (`TEJENTE_OAUTH_NETWORKS=red-de-pruebas`), or `*` for every network. Without it the OAuth endpoints answer 404
# and nothing changes. Read in every environment, so it can be tried on a local server too.
config :tejente_web, TejenteWeb.OAuth,
  enabled_networks:
    (fn raw ->
       names =
         raw
         |> String.split(",", trim: true)
         |> Enum.map(&String.trim/1)
         |> Enum.reject(&(&1 == ""))

       if "*" in names, do: :all, else: names
     end).(env.("TEJENTE_OAUTH_NETWORKS") || "")

# Release metadata (SPRINT-047): the GitHub Actions run number and the commit of the image, read at
# startup from the environment the image carries (BUILD_NUMBER, GIT_COMMIT; GITHUB_SHA as fallback).
# Both are optional so a release started by hand or a local run still starts, and the panel and
# `whoami` fall back to the plain mix.exs version. Outside production the build number is not read:
# it is a CI release fact, so local development never shows a stale one.
config :tejente_web, :build,
  build_number: if(config_env() == :prod, do: env.("BUILD_NUMBER"), else: nil),
  commit: env.("GIT_COMMIT") || env.("GITHUB_SHA")

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :tejente_web, TejenteWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/tejente_web/router\.ex$"E,
        ~r"lib/tejente_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

# Custody limits and signed link lifetimes (CU6, CU10, CU13, ADR-091): the start fails on an invalid value,
# naming it. Tests keep the defaults of the code whatever the shell has.
if config_env() != :test do
  custody =
    case Tejente.Knowledge.Shared.Infrastructure.Settings.custody(System.get_env()) do
      {:ok, custody} -> custody
      {:error, message} -> raise message
    end

  config :tejente_knowledge, :overrides,
    custody_default_bytes: custody.default_bytes,
    custody_max_bytes: custody.max_bytes,
    custody_chunk_bytes: custody.chunk_bytes,
    custody_concurrent_transfers: custody.concurrent_transfers,
    custody_stage_seconds: custody.chunked_link_seconds

  config :tejente_web, TejenteWeb.SignedLinks,
    upload_seconds: custody.upload_link_seconds,
    download_seconds: custody.download_link_seconds,
    chunked_seconds: custody.chunked_link_seconds
end

# Reading documents (ADR-099). The programs are those of Poppler, found once when the node starts.
config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.PdfReader,
  pdftotext: System.find_executable("pdftotext") || "/usr/bin/pdftotext",
  pdfinfo: System.find_executable("pdfinfo") || "/usr/bin/pdfinfo"

if config_env() != :test do
  case Tejente.Knowledge.Shared.Infrastructure.Settings.ingest_max_pages(System.get_env()) do
    {:ok, pages} -> config :tejente_knowledge, :overrides, ingest_max_pages: pages
    {:error, message} -> raise message
  end
end

# `TEJENTE_START_POOLS=0` (ADR-075): no repo nor anything that needs one is started, for a VM that only
# migrates (`rel/overlays/bin/migrate`), so it does not take a whole budget of connections.
start_pools? = env.("TEJENTE_START_POOLS") != "0"

if not start_pools? do
  for app <- [:tejente_networks, :tejente_knowledge, :tejente_accounts, :tejente_web] do
    config app, start_pools: false
  end
end

if config_env() == :test do
  # the same budget function as production, with the `max_connections` of the test server
  # (100, the default of Postgres and of CI, unless `TEJENTE_DB_MAX_CONNECTIONS` says otherwise)
  pools =
    Tejente.Shared.PoolBudget.test_pools(int_env.(env.("TEJENTE_DB_MAX_CONNECTIONS"), 100))

  for {app, repo} <- [
        # hex:repo_list
        {:tejente_networks, Tejente.Networks.Shared.Infrastructure.Repo},
        {:tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.Repo},
        {:tejente_accounts, Tejente.Accounts.Shared.Infrastructure.Repo},
        {:tejente_event_bus, Tejente.EventBus.TestRepo}
      ] do
    config app, repo, pool_size: Keyword.fetch!(pools, context.(app))
  end
end

if config_env() == :prod do
  # a release serves HTTP (the umbrella has no `phx.server` to start it)
  config :tejente_web, TejenteWeb.Endpoint, server: true

  database_url =
    env.("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  # `LISTEN` and the migrations need a session with Postgres, so they skip a pooler in transaction mode
  # (`Tejente.EventBus.DirectConnection`); without the variable they use DATABASE_URL.
  config :tejente_event_bus, direct_database_url: env.("DATABASE_DIRECT_URL")

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  # ADR-075: the process declares how many connections it may open and each context its share
  budget =
    case Tejente.Shared.PoolBudget.read(System.get_env()) do
      {:ok, budget} -> budget
      {:error, message} -> raise message
    end

  # to stderr: a release reads this file before Logger is up and would drop the message
  if budget.warning && start_pools?, do: IO.puts(:stderr, "[warning] " <> budget.warning)

  for {app, repo} <- [
        # hex:repo_list
        {:tejente_networks, Tejente.Networks.Shared.Infrastructure.Repo},
        {:tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.Repo},
        {:tejente_accounts, Tejente.Accounts.Shared.Infrastructure.Repo}
      ] do
    config app, repo,
      url: database_url,
      pool_size: Keyword.fetch!(budget.pools, context.(app)),
      socket_options: maybe_ipv6
  end

  # The core's adapters (ADR-024, ADR-026): everything it reads from the environment, validated
  # in one place (`Settings`, ID4). The dimensions are those of the embedding model: they are
  # fixed in the database by the migration that creates `vector_index`.
  settings =
    case Tejente.Knowledge.Shared.Infrastructure.Settings.read(System.get_env()) do
      {:ok, settings} -> settings
      {:error, message} -> raise message
    end

  config :tejente_knowledge,
    embedding_dimensions: String.to_integer(env.("TEJENTE_EMBEDDING_DIMENSIONS") || "1024")

  config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.OpenRouter,
    api_key: settings.open_router.api_key,
    embedding_model: settings.open_router.embedding_model,
    llm_model: settings.open_router.llm_model,
    judge_model: settings.open_router.judge_model,
    zero_retention: settings.open_router.zero_retention,
    usage_log: Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog,
    # AIK3, AIK4: a network may pay with its own key, or have to
    network_key: {TejenteWeb.NetworkAiKey, :load},
    network_key_result: {TejenteWeb.NetworkAiKey, :record}

  # OR10: the limit of files of the networks born from open registration
  config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.EctoStorageLedger,
    limit: {TejenteWeb.OpenRegistration, :storage_limit}

  config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.DiskVault,
    dir: settings.vault.dir,
    key: settings.vault.key

  config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.WebhookNotifier,
    url: settings.webhook_url

  # AD7, AD9, ADR-105: `TEJENTE_VAULT_BACKEND=s3` keeps the files and the parts of uploads in a bucket, so
  # `TEJENTE_VAULT_DIR` is optional then (`dir` above is nil without it); the master key above is needed
  # either way. Without the variable nothing of S3 is set.
  vault =
    if settings.s3,
      do: Tejente.Knowledge.Shared.Infrastructure.S3Vault,
      else: Tejente.Knowledge.Shared.Infrastructure.DiskVault

  # TN10: what the purge of a deleted network removes files with, on disk and on S3
  config :tejente_knowledge, vault: vault

  if settings.s3 do
    config :tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.S3Vault, s3: settings.s3

    # AD8: the objects of what was shredded are removed every `TEJENTE_JOBS_INTERVAL`, as the other jobs
    if settings.jobs_interval > 0,
      do:
        config(:tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.S3Vault.Cleaner,
          interval: round(settings.jobs_interval * 1000)
        )
  end

  config :tejente_web, TejenteWeb.Composition,
    embedder: Tejente.Knowledge.Shared.Infrastructure.OpenRouterEmbedder,
    # the system check of the onboarding (ON5): a real call to the models above
    ai_probe: Tejente.Knowledge.Shared.Infrastructure.OpenRouterProbe,
    llm:
      if(settings.open_router.llm_model,
        do: Tejente.Knowledge.Shared.Infrastructure.OpenRouterLlm,
        else: Tejente.Knowledge.Shared.Infrastructure.NoLlm
      ),
    judge:
      if(settings.open_router.judge_model,
        do: Tejente.Knowledge.Shared.Infrastructure.OpenRouterDecisions,
        else: Tejente.Knowledge.Shared.Infrastructure.NoJudge
      ),
    vault: vault,
    reader: Tejente.Knowledge.Shared.Infrastructure.FileReader

  # The first instance admin: created at every start if missing (never resets an existing password).
  case {env.("TEJENTE_ADMIN_EMAIL"), env.("TEJENTE_ADMIN_PASSWORD")} do
    {nil, nil} ->
      :ok

    {email, password} when is_binary(email) and is_binary(password) ->
      config :tejente_web, :instance_admin, email: email, password: password

    _ ->
      raise "Set both TEJENTE_ADMIN_EMAIL and TEJENTE_ADMIN_PASSWORD (or neither)"
  end

  # Outgoing mail (ML1, ML3, ADR-115): Resend or SMTP; without either, invitations show the link only.
  case TejenteWeb.Mail.Environment.read(env) do
    {:ok, mail} -> config :tejente_web, TejenteWeb.Mail, mail
    {:error, message} -> raise message
  end

  # ML6: a network may only name public servers on the usual ports, unless this lifts it
  config :tejente_web, TejenteWeb.Mail.NetworkMail,
    allow_private: env.("TEJENTE_MAIL_ALLOW_PRIVATE") == "true"

  config :tejente_web,
    thresholds: settings.thresholds,
    check_embedding_model: true

  # ADR-039: the phrasings per claim and the alias index, without a deploy.
  # The links an ingest suggests (IN13, IN17) are set only when the variable says so, so the
  # default of the core stands otherwise: a threshold from 0 (exclusive) to 1 and a positive
  # maximum, anything else is ignored. Like every setting in this block they apply in production
  # only; in development and tests the defaults of the core stand.
  suggested_links =
    Enum.reject(
      [
        suggest_links: links_env.(env.("TEJENTE_SUGGEST_LINKS")),
        link_threshold: float_env.(env.("TEJENTE_LINK_THRESHOLD")),
        max_links_per_claim:
          case int_env.(env.("TEJENTE_MAX_LINKS_PER_CLAIM"), nil) do
            n when is_integer(n) and n > 0 -> n
            _ -> nil
          end
      ],
      fn {_key, value} -> is_nil(value) end
    )

  config :tejente_knowledge,
         :overrides,
         [
           handoff_per_hour: settings.handoff_limit_per_hour,
           claim_questions: int_env.(env.("TEJENTE_CLAIM_QUESTIONS"), 3),
           index_aliases: bool_env.(env.("TEJENTE_INDEX_ALIASES"), true),
           alias_excerpt: bool_env.(env.("TEJENTE_ALIAS_EXCERPT"), true),
           questions_inline: inline_env.(env.("TEJENTE_QUESTIONS_INLINE")),
           gap_crosscheck: bool_env.(env.("TEJENTE_GAP_CROSSCHECK"), true)
         ] ++ suggested_links

  # Periodic processes (ADR-033): every `TEJENTE_JOBS_INTERVAL` seconds, 0 turns them off in this node.
  interval = round(settings.jobs_interval * 1000)

  config :tejente_knowledge, Tejente.Knowledge.Infrastructure.Scheduler,
    deps: {TejenteWeb.Composition, :scheduled_deps},
    processes:
      for(
        process <-
          ~w(deliver_notices expire_claims escalate_disputes purge_subscriptions run_imports index_claim_aliases expire_documents expire_handoffs work_overdue case_overdue skill_follow pointer_health access_expiry pending_verify expire_secrets)a,
        do: {process, [interval: interval]}
      )

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    env.("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  if byte_size(secret_key_base) < 64,
    do:
      raise(
        "SECRET_KEY_BASE must be at least 64 characters long (generate one: mix phx.gen.secret)"
      )

  config :tejente_knowledge,
    event_secret_key:
      env.("EVENT_SECRET_KEY") ||
        Base.encode64(:crypto.hash(:sha256, secret_key_base <> "event-subscriptions"))

  # ML5: derived, so there is one secret to manage; changing SECRET_KEY_BASE makes the stored ones unreadable
  config :tejente_networks, Tejente.Networks.Settings.Infrastructure.NetworkMailCipher,
    key: Base.encode64(:crypto.hash(:sha256, secret_key_base <> "network-mail"))

  # AIK1: derived as the one above, and apart from it
  config :tejente_networks, Tejente.Networks.Settings.Infrastructure.NetworkAiKeyCipher,
    key: Base.encode64(:crypto.hash(:sha256, secret_key_base <> "network-ai-key"))

  # derived, so there is one secret to manage; set MCP_SECRET_KEY_BASE to rotate it apart
  config :tejente_web,
    mcp_secret_key_base:
      env.("MCP_SECRET_KEY_BASE") ||
        Base.encode64(:crypto.hash(:sha512, secret_key_base <> "mcp"))

  # The address the browser uses: LiveView refuses a websocket whose Origin is not this one, and links built
  # by the endpoint use it. `TEJENTE_PUBLIC_URL` (https://red.example.com) when set; otherwise this machine,
  # on the port the release listens on (so a local run at http://localhost:4000 just works).
  public_uri =
    URI.parse(env.("TEJENTE_PUBLIC_URL") || "http://localhost:#{env.("PORT") || "4000"}")

  config :tejente_web, TejenteWeb.Endpoint,
    url: [scheme: public_uri.scheme, host: public_uri.host, port: public_uri.port],
    check_origin:
      if(env.("TEJENTE_PUBLIC_URL"),
        do: ["#{public_uri.scheme}://#{public_uri.host}:#{public_uri.port}"],
        else: [
          "http://localhost:#{public_uri.port}",
          "http://127.0.0.1:#{public_uri.port}"
        ]
      )

  config :tejente_web, TejenteWeb.Endpoint,
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## Using releases
  #
  # If you are doing OTP releases, you need to instruct Phoenix
  # to start each relevant endpoint:
  #
  #     config :tejente_web, TejenteWeb.Endpoint, server: true
  #
  # Then you can assemble a release by calling `mix release`.
  # See `mix help release` for more information.

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :tejente_web, TejenteWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: env.("SOME_APP_SSL_KEY_PATH"),
  #         certfile: env.("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :tejente_web, TejenteWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end

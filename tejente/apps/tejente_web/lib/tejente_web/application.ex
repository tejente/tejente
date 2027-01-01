defmodule TejenteWeb.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias TejenteWeb.Mcp.Deliveries

  @impl true
  def start(_type, _args) do
    # TEJENTE_START_POOLS=0 (ADR-075): without repos there is nothing to check at boot nor to serve
    if Application.get_env(:tejente_web, :start_pools, true),
      do: start_web(),
      else: Supervisor.start_link([], strategy: :one_for_one, name: TejenteWeb.Supervisor)
  end

  defp start_web do
    # hex:boot
    # MC26: the name this server holds the rows of its webhook deliveries with (ADR-112)
    Deliveries.new_boot()

    # MC6: refuse to serve with another embedding model than the index was built with
    if Application.get_env(:tejente_web, :check_embedding_model, false),
      do: TejenteWeb.Boot.check_embedding_model!()

    # the network status projection the scheduler reads at every start (idempotent)
    TejenteWeb.Boot.ensure_network_status!()

    # TN13: what older writes left of the networks already deleted
    TejenteWeb.Boot.purge_deleted_networks()

    # composition root: every role must grant only permissions some context declares, and no role is a
    # default one (AUTH21); checked before the first account is made
    Tejente.Accounts.Users.Application.Roles.validate!()

    # the first instance admin from TEJENTE_ADMIN_EMAIL / TEJENTE_ADMIN_PASSWORD (idempotent)
    TejenteWeb.Boot.ensure_instance_admin!()

    children = [
      TejenteWeb.Telemetry,
      {Phoenix.PubSub, name: TejenteWeb.PubSub},
      {Registry, keys: :duplicate, name: TejenteWeb.ListenWaits},
      Deliveries.registry_spec(),
      # mail goes out of the request (a code must not make an answer slower for the accounts that exist)
      {Task.Supervisor, name: TejenteWeb.MailTasks},
      # tests of the mail per account and hour (ML4)
      TejenteWeb.Mail.TestLimit,
      # the probes of the system check outlive the page that asked, so they always clean up (ON7)
      {Task.Supervisor, name: TejenteWeb.SetupTasks},
      TejenteWeb.Setup.Runner,
      # what each sign-in saw in its last system check (WB23)
      TejenteWeb.Setup.LastRun,
      # at most two pictures drawn at a time (DG8)
      TejenteWeb.Diagrams.Limiter,
      # requests of each code and wrong codes of each address, by minute (ADR-143)
      TejenteWeb.RateWindow,
      # large transfers of files in custody at once (CU22, ADR-092)
      TejenteWeb.TransferGate,
      # what the open streams and webhooks share of the configuration of each network (MC38, ADR-126)
      TejenteWeb.Mcp.ConfigCache,
      # Start a worker by calling: TejenteWeb.Worker.start_link(arg)
      # {TejenteWeb.Worker, arg},
      # Start to serve requests, typically the last entry
      TejenteWeb.Endpoint
    ]

    # MCP events: deliver the webhook subscriptions this server holds (MC7, MC26), once the endpoint is up;
    # it is stopped before the endpoint, and releases them. Not in tests, which own their connections.
    children =
      if Application.get_env(:tejente_web, :restore_webhooks, true),
        do: children ++ [Deliveries],
        else: children

    # ADR-158: the imports of whole networks. Off until `runtime.exs` gives it the interval of the other jobs
    imports = Application.get_env(:tejente_web, TejenteWeb.NetworkImports, [])[:interval] || 0

    children =
      if imports > 0,
        do: children ++ [{TejenteWeb.NetworkImports.Runner, imports}],
        else: children

    # SS8 (ADR-084): the skill of every network, once the endpoint can say its address. Off in tests.
    children =
      if Application.get_env(:tejente_web, :ensure_system_skills, true),
        do:
          children ++
            [
              Supervisor.child_spec({Task, &ensure_system_skills/0},
                id: :ensure_system_skills,
                restart: :temporary
              )
            ],
        else: children

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: TejenteWeb.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp ensure_system_skills, do: TejenteWeb.Boot.ensure_system_skills!()

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    TejenteWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end

defmodule Tejente.Knowledge.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Boundary,
    top_level?: true,
    deps: [Tejente.Knowledge.Shared.Infrastructure, Tejente.Knowledge.Infrastructure]

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      Tejente.Knowledge.Shared.Infrastructure.Repo,
      # after the repo: consumers of this context's outbox
      Tejente.Knowledge.Shared.Infrastructure.Outbox,
      # before whoever reads documents (ADR-099)
      Tejente.Knowledge.Shared.Infrastructure.ProgramSlots,
      # AD9: removes the temporary file of a part whose request dies
      {Tejente.Knowledge.Shared.Infrastructure.S3Vault.Scratch,
       dir: Tejente.Knowledge.Shared.Infrastructure.S3Vault.Scratch.default_dir()},
      Tejente.Knowledge.Infrastructure.Scheduler.Supervisor
    ]

    # ADR-073: keeps the trays of `pending` up to date (off in tests, which drive it themselves)
    children =
      if Application.get_env(
           :tejente_knowledge,
           Tejente.Knowledge.Infrastructure.PendingTrays,
           []
         )[:start],
         do: children ++ [Tejente.Knowledge.Infrastructure.PendingTrays],
         else: children

    # WB2: tells the web when a network has new events (off in tests, which start it themselves)
    children =
      if Application.get_env(:tejente_knowledge, :start_event_notifier, true),
        do: children ++ [Tejente.Knowledge.Shared.Infrastructure.EventNotifier],
        else: children

    # AD8: removes from S3 the objects of what was shredded (configured only with the vault on S3)
    cleaner =
      Application.get_env(
        :tejente_knowledge,
        Tejente.Knowledge.Shared.Infrastructure.S3Vault.Cleaner
      )

    children =
      if cleaner,
        do: children ++ [{Tejente.Knowledge.Shared.Infrastructure.S3Vault.Cleaner, cleaner}],
        else: children

    # ADR-157: prepares and sweeps the exports of whole networks (off in tests, which run its rounds)
    exports =
      Application.get_env(:tejente_knowledge, Tejente.Knowledge.Infrastructure.ExportWorker, [])

    children =
      if (exports[:interval] || 0) > 0,
        do: children ++ [{Tejente.Knowledge.Infrastructure.ExportWorker, exports}],
        else: children

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Tejente.Knowledge.Supervisor]

    # TEJENTE_START_POOLS=0 (ADR-075): every child needs the repo, so none is started
    children =
      if Application.get_env(:tejente_knowledge, :start_pools, true), do: children, else: []

    Supervisor.start_link(children, opts)
  end
end

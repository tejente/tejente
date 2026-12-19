defmodule Tejente.Accounts.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Boundary,
    top_level?: true,
    deps: [Tejente.Accounts.Shared.Infrastructure, Tejente.Accounts.Users.Infrastructure]

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      Tejente.Accounts.Shared.Infrastructure.Repo,
      # after the repo: consumers of this context's outbox
      Tejente.Accounts.Shared.Infrastructure.Outbox,
      # the memory of wrong passwords (AUTH18)
      Tejente.Accounts.Users.Infrastructure.LoginThrottle
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Tejente.Accounts.Supervisor]

    # TEJENTE_START_POOLS=0 (ADR-075): every child needs the repo, so none is started
    children =
      if Application.get_env(:tejente_accounts, :start_pools, true), do: children, else: []

    Supervisor.start_link(children, opts)
  end
end

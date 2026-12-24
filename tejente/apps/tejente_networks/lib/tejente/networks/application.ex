defmodule Tejente.Networks.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Networks.Shared.Infrastructure,
      Tejente.Networks.Memberships.Infrastructure,
      Tejente.Networks.Networks.Infrastructure
    ]

  use Application

  alias Tejente.Networks.Memberships.Infrastructure.ExpiryTicker
  alias Tejente.Networks.Networks.Infrastructure.NetworkExpiryTicker

  @impl true
  def start(_type, _args) do
    tickers =
      for ticker <- [ExpiryTicker, NetworkExpiryTicker], ticker.interval() > 0, do: ticker

    children =
      [
        Tejente.Networks.Shared.Infrastructure.Repo,
        # after the repo: consumers of this context's outbox
        Tejente.Networks.Shared.Infrastructure.Outbox
      ] ++ tickers

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Tejente.Networks.Supervisor]

    # TEJENTE_START_POOLS=0 (ADR-075): every child needs the repo, so none is started
    children =
      if Application.get_env(:tejente_networks, :start_pools, true), do: children, else: []

    Supervisor.start_link(children, opts)
  end
end

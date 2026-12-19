defmodule Tejente.Networks.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Boundary,
    top_level?: true,
    deps: [Tejente.Networks.Shared.Infrastructure, Tejente.Networks.Memberships.Infrastructure]

  use Application

  alias Tejente.Networks.Memberships.Infrastructure.ExpiryTicker

  @impl true
  def start(_type, _args) do
    ticker =
      if ExpiryTicker.interval() > 0,
        do: [{ExpiryTicker, interval: ExpiryTicker.interval()}],
        else: []

    children =
      [
        Tejente.Networks.Shared.Infrastructure.Repo,
        # after the repo: consumers of this context's outbox
        Tejente.Networks.Shared.Infrastructure.Outbox
      ] ++ ticker

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Tejente.Networks.Supervisor]

    # TEJENTE_START_POOLS=0 (ADR-075): every child needs the repo, so none is started
    children =
      if Application.get_env(:tejente_networks, :start_pools, true), do: children, else: []

    Supervisor.start_link(children, opts)
  end
end

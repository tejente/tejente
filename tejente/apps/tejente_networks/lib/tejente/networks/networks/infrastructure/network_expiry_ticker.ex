defmodule Tejente.Networks.Networks.Infrastructure.NetworkExpiryTicker do
  @moduledoc """
  Periodic tick for `ExpireNetworks` (OR13, OR14): one supervised GenServer per node, as `ExpiryTicker`; one node
  works at a time (`LockedSweep`). The interval comes from
  `config :tejente_networks, #{inspect(__MODULE__)}, interval: ms`; 0 turns it off.
  """
  use GenServer

  require Logger

  alias Tejente.Networks.Networks.Application.ExpireNetworks
  alias Tejente.Networks.Shared.Infrastructure.LockedSweep

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "The configured interval (ms), 0 when off."
  def interval, do: Application.get_env(:tejente_networks, __MODULE__, [])[:interval] || 0

  @doc "Runs one sweep (tests call it directly); never raises."
  def tick, do: LockedSweep.run(:expire_networks, &sweep/0)

  defp sweep do
    {:ok, done} = ExpireNetworks.run(%{})

    for {network, reason} <- done.failed,
        do: Logger.error("expire_networks failed for #{network}: #{reason}")

    for network <- done.waiting,
        do:
          Logger.warning("no administrator of #{network} could be told that it is to be deleted")
  end

  @impl true
  def init(opts) do
    interval = Keyword.get(opts, :interval, interval())
    if interval > 0, do: schedule(interval)
    {:ok, %{interval: interval}}
  end

  @impl true
  def handle_info(:tick, %{interval: interval} = state) do
    tick()
    if interval > 0, do: schedule(interval)
    {:noreply, state}
  end

  defp schedule(interval), do: Process.send_after(self(), :tick, interval)
end

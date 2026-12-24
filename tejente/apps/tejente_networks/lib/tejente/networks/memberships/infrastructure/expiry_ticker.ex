defmodule Tejente.Networks.Memberships.Infrastructure.ExpiryTicker do
  @moduledoc """
  Periodic tick for `ExpireRoles` (SPRINT-030): one supervised GenServer per node, ticking with
  `Process.send_after` as ADR-033. The interval comes from
  `config :tejente_networks, #{inspect(__MODULE__)}, interval: ms`; 0 turns it off. A failure is logged: the
  access itself never depends on this.

  One node sweeps at a time, and a failure in one network rolls back none of the others (`LockedSweep`).
  """
  use GenServer

  alias Tejente.Networks.Memberships.Application.ExpireRoles
  alias Tejente.Networks.Shared.Infrastructure.LockedSweep

  @interval_key __MODULE__

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "The configured interval (ms), 0 when off."
  def interval, do: Application.get_env(:tejente_networks, @interval_key, [])[:interval] || 0

  @doc "The advisory lock key of the sweep, the same on every node."
  def lock_key, do: LockedSweep.lock_key(:expire_roles)

  @doc "Runs one sweep (tests call it directly); never raises."
  def tick, do: LockedSweep.run(:expire_roles, fn -> ExpireRoles.run(%{}) end)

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

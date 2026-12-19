defmodule TejenteWeb.PendingTrays do
  @moduledoc """
  The trays of `pending` as the operator of the instance sees them, next to the event bus (ADR-073): their
  size and delay by network, the rebuild of a network's trays, and the periodic telemetry. It reads counts,
  never what a tray holds.
  """
  require Logger

  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Pending.Application.Rebuild
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Networks.Networks.Application.ListNetworks
  alias TejenteWeb.Composition

  @doc "`%{network, trays, waiting, items, lag_s}` of every network that has trays or changes waiting."
  def overview do
    for network <- networks(),
        row = row(network),
        row.trays > 0 or row.lag_s > 0,
        do: row
  end

  @doc "Rebuilds every tray of `network` from the tables."
  def rebuild(network) do
    if network in networks(),
      do: Rebuild.network(Composition.scheduled_deps(network)),
      else: {:error, :unknown_network}
  end

  @doc "`[:knowledge, :pending, :trays]` per network, for `:telemetry_poller` (off with the bus lag in tests)."
  def measure do
    if Application.get_env(:tejente_event_bus, :lag_metrics, true) do
      for row <- overview() do
        :telemetry.execute(
          [:knowledge, :pending, :trays],
          Map.take(row, [:trays, :waiting, :items, :lag_s]),
          %{network: row.network}
        )
      end
    end

    :ok
  rescue
    error ->
      Logger.warning("pending trays measurement failed: #{Exception.message(error)}")
      :ok
  end

  # The catalog, not the status projection: a network created since the last start has no row there yet.
  defp networks do
    {:ok, networks} = ListNetworks.run(%{actor: Tejente.Shared.Actor.system()})
    Enum.map(networks, & &1.id)
  end

  defp row(network) do
    %{trays: store} = Stores.postgres()
    scope = Scope.new(network)

    store.stats(scope)
    |> Map.merge(%{network: network, lag_s: store.lag(scope)})
  end
end

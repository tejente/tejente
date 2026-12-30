defmodule Tejente.Knowledge.Shared.Infrastructure.AreaRetirementSubscriber do
  @moduledoc """
  AR4, AR6: a network admin asked to retire an area; the core answers whether it is empty (`AreaUsage`) with
  `AreaRetirementConfirmed` or `AreaRetirementRejected` (counts only). The area is `retiring`, so no new write
  can enter it meanwhile. Idempotent: asking twice answers twice with the same result. The deps of the network
  come from the composition root: `config :tejente_knowledge, #{inspect(__MODULE__)}, deps: {Module, :function}`.
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.Knowledge.Shared.Application.AreaUsage
  alias Tejente.Knowledge.Shared.Infrastructure.{Outbox, Transaction}
  alias Tejente.KnowledgeContracts.{AreaRetirementConfirmed, AreaRetirementRejected}
  alias Tejente.NetworksContracts.AreaRetirementRequested

  @impl true
  def name, do: "knowledge.area_retirement"

  @impl true
  def subscribed_to, do: [AreaRetirementRequested]

  @impl true
  def handle(%AreaRetirementRequested{} = event) do
    {m, f} = :tejente_knowledge |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:deps)
    handle(event, apply(m, f, [event.network_id]), &publish/1)
  end

  # The outbox rows are written in a transaction, as every event of this context.
  defp publish(events), do: Transaction.run(fn -> Outbox.publish(events) end)

  @doc "Handles `event` with explicit deps and the function that publishes the answer (tests)."
  def handle(%AreaRetirementRequested{network_id: network, area_id: area}, deps, publish) do
    usage = usage(deps, area)

    answer =
      if usage.empty?,
        do: %AreaRetirementConfirmed{network_id: network, area_id: area},
        else: %AreaRetirementRejected{
          network_id: network,
          area_id: area,
          counts: Map.drop(usage, [:empty?]) |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)
        }

    publish.([answer])
  end

  # Counted under the lock of the area (FM76): what was coming in is stored by then, and what comes after
  # reads that the area is being retired. A deleted network takes no lock of live writes.
  defp usage(d, area) do
    if d.network_status.status(d.scope) == :deleted,
      do: AreaUsage.run(d, area),
      else: d.uow.in_area(d.scope, area, fn _tx -> AreaUsage.run(d, area) end)
  end
end

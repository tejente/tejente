defmodule Tejente.Networks.Settings.Application.RequestAreaRetirement do
  @moduledoc """
  AR4, AR5: a network admin asks to retire an area. The area becomes `retiring` at once, which makes the core
  refuse new writes in it, and `AreaRetirementRequested` is published; the core checks that the area is empty
  and answers with a confirmation (the area leaves the tree, its id is reserved) or a rejection (it is active
  again, with what blocked it). An area with sub-areas cannot be asked. Asking again for an area that is already
  retiring publishes the request again (the answer may have been lost): that is the screen's "Reintentar".
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Settings.Application.Areas
  alias Tejente.Networks.Settings.Domain.AreaTree
  alias Tejente.NetworksContracts.AreaRetirementRequested

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      net = network.id.value

      case current_status(deps, net, input[:area_id]) do
        "retiring" -> republish(deps, net, input[:area_id], caller)
        _ -> begin(input, deps, caller)
      end
    end
  end

  defp begin(input, deps, caller) do
    with {:ok, result} <- mark_retiring(input, deps),
         :ok <-
           deps.transaction.run(fn -> request(deps, input[:network], input[:area_id], caller) end) do
      {:ok, Map.put(result, :status, :retiring)}
    end
  end

  defp mark_retiring(input, deps) do
    Areas.change(
      input,
      deps,
      fn settings ->
        with {:ok, areas} <- AreaTree.begin_retirement(settings.areas, input[:area_id]),
             do: {:ok, areas, input[:area_id]}
      end,
      nil
    )
  end

  defp republish(deps, network, area_id, caller) do
    with :ok <- deps.transaction.run(fn -> request(deps, network, area_id, caller) end),
         do: {:ok, %{area_id: area_id, status: :retiring}}
  end

  defp request(deps, network, area_id, caller),
    do:
      deps.event_bus.publish([
        %AreaRetirementRequested{network_id: network, area_id: area_id, actor_id: caller.actor_id}
      ])

  defp current_status(deps, network, area_id) do
    area =
      Enum.find((deps.settings.search(network) || %{areas: []}).areas, &(&1["id"] == area_id))

    area && area["status"]
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

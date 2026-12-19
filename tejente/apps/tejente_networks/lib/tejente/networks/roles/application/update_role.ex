defmodule Tejente.Networks.Roles.Application.UpdateRole do
  @moduledoc """
  RO1, RP2, RP3: the admin changes the name, the description or the matrix of a role; its id never changes and
  an archived role is read only. Nothing is announced when nothing changes.

  `input`: `actor`, `network`, `role_id`, and any of `name`, `description` (blank removes it), `set`
  (`[%{area, level, visibility}]`), `unset` (`[%{area, what}]`), plus `reason` and `request_id`. Returns
  `{:ok, %{id, name, description}}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Roles.Application.CatalogAdmin
  alias Tejente.Networks.Roles.Domain.Role
  alias Tejente.NetworksContracts.RoleMatrixChanged

  @actions ["updated", "matrix_changed"]

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, network, actor_id} <- CatalogAdmin.admin(input, deps, :manage) do
      deps.transaction.run(fn -> change(deps, network, input, actor_id) end)
    end
  end

  defp change(deps, network, input, actor_id) do
    case CatalogAdmin.replayed(deps, network, @actions, input[:role_id], input[:request_id]) do
      {:replay, result} -> {:ok, result}
      :new -> apply_change(deps, network, input, actor_id)
      error -> error
    end
  end

  defp apply_change(deps, network, input, actor_id) do
    with {:ok, role} <- CatalogAdmin.find_locked(deps, network, input[:role_id]),
         {:ok, {next, events}} <- Role.update(role, Map.take(input, [:name, :description])),
         {:ok, asked} <-
           CatalogAdmin.matrix_changes(deps, next, input[:set] || [], input[:unset] || []),
         changes = CatalogAdmin.effective_changes(deps, next, asked),
         :ok <- save(deps, role, next, events, changes, input, actor_id) do
      {:ok, CatalogAdmin.to_map(next)}
    end
  end

  defp save(_deps, _role, _next, [], %{cells: [], visibility: []}, _input, _actor), do: :ok

  defp save(deps, role, next, events, changes, input, actor_id) do
    matrix? = changes.cells != [] or changes.visibility != []

    matrix_events =
      if matrix?,
        do: [%RoleMatrixChanged{network_id: next.network_id, role_id: next.id}],
        else: []

    action = if events == [], do: "matrix_changed", else: "updated"

    described =
      for key <- [:name, :description], Map.get(role, key) != Map.get(next, key), reduce: %{} do
        acc -> Map.put(acc, Atom.to_string(key), [Map.get(role, key), Map.get(next, key)])
      end

    described = Map.merge(described, CatalogAdmin.described(changes))

    with :ok <- write_card(deps, next, events),
         :ok <- CatalogAdmin.apply_changes(deps, next, changes),
         :ok <- CatalogAdmin.record(deps, next, actor_id, action, input, described),
         do: deps.event_bus.publish(events ++ matrix_events)
  end

  defp write_card(_deps, _role, []), do: :ok
  defp write_card(deps, role, _events), do: deps.roles.update(role)

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

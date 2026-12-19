defmodule Tejente.Networks.Roles.Application.CreateRole do
  @moduledoc """
  RO1, RP2, RP4: the admin of a network adds a role to its catalog. The id comes from the name (`role:<slug>`)
  and names are unique in a network, so a second role with the same slug is `{:already_exists, Role, id}`.

  `input`: `actor`, `network`, `name`, optional `description`, `template` (a birth template), `matrix`
  (`[%{area, level}]`, which replaces the cells a template for internal areas would give), `reason` and
  `request_id` (a repeat returns the role, and writes nothing). Returns `{:ok, %{id, name, description}}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Roles.Application.CatalogAdmin
  alias Tejente.Networks.Roles.Domain.Role
  alias Tejente.NetworksContracts.RoleMatrixChanged

  @impl true
  def run(input, deps \\ deps()) do
    matrix = input[:matrix]

    with {:ok, network, actor_id} <- CatalogAdmin.admin(input, deps, :manage),
         {:ok, {role, events}} <-
           Role.create(network, input[:name], input[:description],
             template: input[:template],
             matrix?: is_list(matrix)
           ) do
      deps.transaction.run(fn -> create(deps, role, events, matrix || [], input, actor_id) end)
    end
  end

  defp create(deps, role, events, matrix, input, actor_id) do
    case CatalogAdmin.replayed(deps, role.network_id, ["created"], role.id, input[:request_id]) do
      {:replay, result} -> {:ok, result}
      :new -> save(deps, role, events, matrix, input, actor_id)
      error -> error
    end
  end

  defp save(deps, role, events, matrix, input, actor_id) do
    entries = Enum.map(matrix, &Map.take(&1, [:area, :level]))

    with {:ok, changes} <- CatalogAdmin.matrix_changes(deps, role, entries, []),
         :ok <- deps.roles.save(role),
         :ok <- CatalogAdmin.apply_changes(deps, role, changes),
         :ok <- record(deps, role, input, actor_id, changes),
         :ok <- deps.event_bus.publish(events ++ matrix_events(role, changes)),
         do: {:ok, CatalogAdmin.to_map(role)}
  end

  defp record(deps, role, input, actor_id, changes) do
    described =
      changes
      |> CatalogAdmin.described()
      |> Map.merge(%{"name" => role.name, "template" => role.template})

    CatalogAdmin.record(deps, role, actor_id, "created", input, described)
  end

  defp matrix_events(_role, %{cells: []}), do: []

  defp matrix_events(role, _changes),
    do: [%RoleMatrixChanged{network_id: role.network_id, role_id: role.id}]

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

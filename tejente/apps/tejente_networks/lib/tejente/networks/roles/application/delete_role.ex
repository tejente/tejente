defmodule Tejente.Networks.Roles.Application.DeleteRole do
  @moduledoc """
  RO2: the admin deletes a role, only when nobody holds it, no area uses it (owner, steward or delegation)
  and no open invitation carries it. Otherwise
  `{:error, {:role_in_use, %{members: [actor ids], areas: [area ids], invitations: [actor ids]}}}`.
  The roles of the members and of the areas are read with the memberships locked, so a grant that races
  with the delete cannot leave a person holding a role that is gone.

  `input`: `actor`, `network`, `role_id`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Roles.Application.CatalogAdmin
  alias Tejente.Networks.Roles.Domain.Role

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, network, actor_id} <- CatalogAdmin.admin(input, deps, :manage) do
      deps.transaction.run(fn -> delete(deps, network, input[:role_id], actor_id) end)
    end
  end

  defp delete(deps, network, id, actor_id) do
    with {:ok, role} <- CatalogAdmin.find(deps, network, id),
         _locked = deps.memberships.list_locked(network),
         :ok <- CatalogAdmin.unused(CatalogAdmin.usage(deps, network, id)),
         {_role, events} = Role.delete(role),
         :ok <- deps.roles.delete(network, id),
         :ok <- CatalogAdmin.record(deps, role, actor_id, "deleted", %{}, %{}),
         do: deps.event_bus.publish(events)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

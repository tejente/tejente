defmodule Tejente.Networks.Roles.Application.ArchiveRole do
  @moduledoc """
  RP8: the admin archives a role: it keeps its data and history and can no longer be given. Refused, with the
  same rule and error as deleting it (`{:role_in_use, ...}`), while a person holds it, an area uses it (owner,
  steward or delegation) or an open invitation carries it. Archiving an archived role changes nothing.

  `input`: `actor`, `network`, `role_id`, `reason`. Returns `{:ok, %{id, name, description}}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Roles.Application.CatalogAdmin
  alias Tejente.Networks.Roles.Domain.Role

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, network, actor_id} <- CatalogAdmin.admin(input, deps, :write),
         :ok <- not_the_admin_role_id(input[:role_id]),
         :ok <- reason(input[:reason]) do
      deps.transaction.run(fn -> archive(deps, network, input, actor_id) end)
    end
  end

  defp reason(text) do
    if is_binary(text) and String.trim(text) != "",
      do: :ok,
      else: {:error, {:invalid, Role, :reason}}
  end

  # The memberships are locked, so a grant that races with this cannot leave a person with an archived role;
  # then the role (the order of deleting), so a change that races with this cannot write it back as active.
  defp archive(deps, network, input, actor_id) do
    _locked = deps.memberships.list_locked(network)

    with {:ok, role} <- CatalogAdmin.find_locked(deps, network, input[:role_id]),
         :ok <- not_the_admin_role(role) do
      case Role.archive(role, deps.clock.utc_now()) do
        {_role, []} -> {:ok, CatalogAdmin.to_map(role)}
        {archived, events} -> save(deps, network, archived, events, input, actor_id)
      end
    end
  end

  # SPRINT-030: the admin role is never archived, even when nobody holds it: the network would lose the way
  # to be administered.
  defp not_the_admin_role_id("role:admin"), do: {:error, :admin_role_protected}
  defp not_the_admin_role_id(_id), do: :ok

  defp not_the_admin_role(role) do
    if role.id == "role:admin" or role.template == "admin",
      do: {:error, :admin_role_protected},
      else: :ok
  end

  defp save(deps, network, role, events, input, actor_id) do
    with :ok <- CatalogAdmin.unused(CatalogAdmin.usage(deps, network, role.id)),
         :ok <- deps.roles.update(role),
         :ok <- CatalogAdmin.record(deps, role, actor_id, "archived", input, %{}),
         :ok <- deps.event_bus.publish(events),
         do: {:ok, CatalogAdmin.to_map(role)}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

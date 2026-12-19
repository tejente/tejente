defmodule Tejente.Networks.Roles.Application.ListRoles do
  @moduledoc """
  RO1: the catalog of a network for its admin, by name, with what each role does: how many people hold
  it, how many areas it owns or stewards, how many delegations name it, and how many open invitations
  carry it. `input`: `actor`, `network`. Returns `{:ok, [map]}` with `id`, `name`, `description`, `holders`,
  `owned`, `stewarded`, `delegated`, `invitations`, `state`, `template` and `areas` (how many areas the matrix
  gives it some level in).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Application.CatalogAdmin
  alias Tejente.Networks.Roles.Domain.Matrix
  alias Tejente.Networks.Settings.Domain.RoleUsage

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, network, _actor} <- CatalogAdmin.admin(input, deps, :read) do
      settings = CatalogAdmin.settings(deps, network)
      cells = deps.roles.cells(network)
      visibility = deps.roles.visibility(network)
      by_area = RoleUsage.by_role(settings.areas)
      members = deps.memberships.list(network)
      now = deps.clock.utc_now()
      active = Map.new(members, &{&1.actor_id, Membership.active_roles(&1, now)})
      open = open_invitations(deps, network, now)

      {:ok,
       for role <- deps.roles.list(network) do
         usage = by_area[role.id] || %{owned: [], stewarded: [], delegated: []}

         role
         |> CatalogAdmin.to_map()
         |> Map.merge(%{
           holders: Enum.count(active, fn {_actor, roles} -> role.id in roles end),
           owned: length(usage.owned),
           stewarded: length(usage.stewarded),
           delegated: length(usage.delegated),
           invitations: Enum.count(open, &(role.id in &1.roles)),
           state: role.state,
           template: role.template,
           areas:
             settings.areas
             |> Matrix.of_role(role, cells, visibility)
             |> Enum.count(& &1.level)
         })
       end}
    end
  end

  defp open_invitations(deps, network, now) do
    Enum.filter(
      deps.invitations.list(network),
      &Tejente.Networks.Memberships.Domain.Invitation.open?(&1, now)
    )
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

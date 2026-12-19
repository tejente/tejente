defmodule Tejente.Networks.Memberships.Application.ListMembers do
  @moduledoc "MB2: the members of a network for its admin: actor, kind, roles, when each role ends, admin flag and when it joined (`nil` before it was kept), never the user id."
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Membership

  @spec run(map(), map()) :: {:ok, [map()]} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      now = deps.clock.utc_now()

      members =
        for m <- deps.memberships.list(network.id.value),
            do: %{
              actor_id: m.actor_id,
              name: Membership.display_name(m),
              kind: m.kind,
              roles: Membership.active_roles(m, now),
              role_until: Map.take(m.role_until, Membership.active_roles(m, now)),
              admin: m.admin,
              joined_at: m.joined_at
            }

      {:ok, members}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

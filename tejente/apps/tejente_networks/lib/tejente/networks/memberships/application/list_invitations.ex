defmodule Tejente.Networks.Memberships.Application.ListInvitations do
  @moduledoc "IV1: the invitations of a network with their display state (`pending | expired | accepted | revoked`), newest first. Never a token."
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Invitation

  @spec run(map(), map()) :: {:ok, [map()]} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      now = Invitations.now(deps)

      {:ok,
       for i <- deps.invitations.list(network.id.value) do
         %{
           id: i.id,
           email: i.email,
           actor_id: i.actor_id,
           kind: i.kind,
           roles: i.roles,
           admin: i.admin,
           expires_at: i.expires_at,
           state: Invitation.state(i, now)
         }
       end}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

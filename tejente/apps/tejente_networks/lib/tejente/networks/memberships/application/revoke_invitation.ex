defmodule Tejente.Networks.Memberships.Application.RevokeInvitation do
  @moduledoc "IV1: a network admin revokes a pending invitation; its link stops working. Accepted ones cannot be revoked."
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Invitation

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps),
         %Invitation{status: :pending} = i <-
           deps.invitations.get(network.id.value, input[:id]) || {:error, :not_found} do
      deps.transaction.run(fn -> revoke(deps, i, caller.actor_id) end)
    else
      %Invitation{} -> {:error, :not_pending}
      other -> other
    end
  end

  defp revoke(deps, invitation, by) do
    with :ok <- deps.invitations.update(%{invitation | status: :revoked}),
         do: Invitations.log_invitation(deps, "invitation.revoked", invitation, by)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

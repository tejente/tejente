defmodule Tejente.Networks.Memberships.Application.ResendInvitation do
  @moduledoc """
  IV4: a network admin resends an invitation that is pending or expired: a **new token** replaces the old
  one (the previous link stops working) and the expiry restarts. Accepted or revoked ones cannot be resent,
  nor one with a role that can no longer be given (RP8): an expired one does not keep a role from being archived.
  It counts for the invitations of a day (OR6). Returns the token once.
  """
  alias Tejente.Networks.Memberships.Application.{Awaiting, Invitations}
  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Roles.Domain.Catalog

  @spec run(map(), map()) ::
          {:ok, %{invitation: Invitation.t(), token: String.t()}} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps),
         %Invitation{status: :pending} = i <-
           deps.invitations.get(network.id.value, input[:id]) || {:error, :not_found},
         :ok <- free(deps, network.id.value, i) do
      reissue(deps, network, i, caller.actor_id)
    else
      %Invitation{} -> {:error, :not_pending}
      other -> other
    end
  end

  # the invitation of one who waits since an import is theirs: their own name does not stand in its way
  defp free(deps, network, invitation) do
    waiting = Awaiting.own(deps, network, invitation)
    Invitations.actor_free?(deps, network, invitation.actor_id, invitation.id, waiting)
  end

  defp reissue(deps, network, invitation, by) do
    {fresh, token} = Invitation.reissue(invitation, Invitations.now(deps))

    with :ok <- deps.transaction.run(fn -> save(deps, network, fresh, by) end),
         do: {:ok, %{invitation: fresh, token: token}}
  end

  # the memberships are locked, as when a role is archived, so neither misses the other
  defp save(deps, network, invitation, by) do
    with :ok <- Invitations.daily_limit(deps, network), do: replace(deps, invitation, by)
  end

  defp replace(deps, invitation, by) do
    _locked = deps.memberships.list_locked(invitation.network_id)

    with :ok <- Catalog.ensure(deps, invitation.network_id, invitation.roles),
         :ok <- deps.invitations.update(invitation),
         do: Invitations.log_invitation(deps, "invitation.resent", invitation, by)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

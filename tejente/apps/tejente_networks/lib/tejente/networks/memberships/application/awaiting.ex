defmodule Tejente.Networks.Memberships.Application.Awaiting do
  @moduledoc false
  # Shared steps of what an administrator does with those who wait since an import (NI18..NI20).
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Invitation

  def find(deps, network, actor_id) do
    case Enum.find(deps.memberships.awaiting(network), &(&1.actor_id == actor_id)) do
      nil -> {:error, {:not_found, :awaiting, actor_id}}
      member -> {:ok, member}
    end
  end

  # one at a time in a network, so that two who press at once make one invitation each
  def lock(deps, network), do: deps.account_lock.lock("awaiting:" <> network)

  @doc "The actor id of the one who waits whose invitation `invitation` is, or nil."
  def own(deps, network, invitation) do
    Enum.find_value(deps.memberships.awaiting(network), fn member ->
      (member.actor_id == invitation.actor_id and same_email?(member.email, invitation.email)) &&
        member.actor_id
    end)
  end

  def same_email?(nil, _email), do: false
  def same_email?(_email, nil), do: false
  def same_email?(one, other), do: String.downcase(one) == String.downcase(other)

  @doc "The pending invitations of `actor_id`, open or expired."
  def pending(deps, network, actor_id) do
    Enum.filter(
      deps.invitations.list(network),
      &(&1.actor_id == actor_id and &1.status == :pending)
    )
  end

  def open?(deps, invitation), do: Invitation.open?(invitation, Invitations.now(deps))

  @doc "Revokes their pending invitations, inside the transaction: their links stop working."
  def revoke(deps, network, actor_id, by) do
    Enum.each(pending(deps, network, actor_id), fn invitation ->
      :ok = deps.invitations.update(%{invitation | status: :revoked})
      :ok = Invitations.log_invitation(deps, "invitation.revoked", invitation, by)
    end)
  end
end

defmodule Tejente.Networks.Memberships.Application.AcceptInvitation do
  @moduledoc """
  IV3: a logged-in user accepts an invitation with its token. In one transaction, with the invitation row
  locked (two accepts of one token: one wins): the invitation is still open, the user is not yet a member,
  the actor name is still free, its roles can still be given (RP8), the membership (with its roles and admin flag) is created and the invitation
  marked accepted. Every refusal about the token is `:invalid_invitation`. A platform account is refused,
  `:account_not_eligible` (AUTH21), and the invitation stays open; the account is locked before anything.

  `input`: `user_id`, `token`. Returns `{:ok, %{network, actor_id}}`.
  """
  alias Tejente.Networks.Memberships.Application.{Awaiting, Eligibility, Invitations}
  alias Tejente.Networks.Memberships.Domain.{Invitation, Membership}
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Roles.Domain.Catalog

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with true <-
           (is_binary(input[:token]) and is_binary(input[:user_id])) or
             {:error, :invalid_invitation} do
      deps.transaction.run(fn ->
        :ok = deps.account_lock.lock(input.user_id)
        :ok = lock_awaiting(deps, input.token)
        accept(deps, input)
      end)
    end
  end

  # Who accepts may be one who waits since an import: correcting or discarding them takes this lock too, so a
  # member who has just joined is never discarded. It is taken before the row of the invitation, as they do.
  defp lock_awaiting(deps, token) do
    case deps.invitations.search_by_hash(Invitation.hash(token)) do
      %Invitation{network_id: network} -> Awaiting.lock(deps, network)
      nil -> :ok
    end
  end

  defp accept(deps, input) do
    with %Invitation{} = i <- deps.invitations.get_locked(Invitation.hash(input.token)),
         true <- Invitation.open?(i, Invitations.now(deps)),
         {:ok, id} <- Lifecycle.parse_id(i.network_id),
         {:ok, network} <- Lifecycle.find(deps, id),
         :ok <- Invitations.not_deleted(network),
         :ok <- Catalog.ensure(deps, i.network_id, i.roles) do
      join(deps, i, input.user_id)
    else
      _ -> {:error, :invalid_invitation}
    end
  end

  defp join(deps, i, user_id) do
    with :ok <- not_member(deps, i, user_id),
         :ok <- Eligibility.check(deps, user_id),
         :ok <- actor_available(deps, i),
         {:ok, member} <-
           Membership.new(%{
             user_id: user_id,
             network_id: i.network_id,
             actor_id: i.actor_id,
             kind: i.kind,
             roles: i.roles,
             admin: i.admin
           }),
         :ok <- deps.memberships.save(as_they_waited(deps, member)),
         :ok <- deps.memberships.remove_awaiting(i.network_id, i.actor_id),
         :ok <- deps.invitations.update(%{i | status: :accepted, accepted_by: user_id}),
         :ok <- joined(deps, i) do
      {:ok, %{network: i.network_id, actor_id: i.actor_id}}
    end
  end

  # who waited since an import keeps their name, and the end and reason of their roles (ADR-158). A name that a
  # member has taken meanwhile is not given twice: they join with their actor id alone (NI11)
  defp as_they_waited(deps, member) do
    case Enum.find(
           deps.memberships.awaiting(member.network_id),
           &(&1.actor_id == member.actor_id)
         ) do
      nil ->
        member

      waited ->
        %{
          member
          | name: free_name(deps, member.network_id, waited.name),
            role_until: Map.take(waited.role_until, member.roles),
            role_reason: Map.take(waited.role_reason, member.roles)
        }
    end
  end

  defp free_name(_deps, _network, nil), do: nil

  defp free_name(deps, network, name) do
    if Enum.any?(deps.memberships.list(network), &Membership.called?(&1, name)),
      do: nil,
      else: name
  end

  # the person who accepts is who adds themselves
  defp joined(deps, i) do
    Invitations.log(deps, i.network_id, %{
      event: "member.added",
      by: i.actor_id,
      on: i.actor_id,
      detail: %{
        "invitationId" => i.id,
        "kind" => to_string(i.kind),
        "roles" => i.roles,
        "admin" => i.admin == true
      }
    })
  end

  defp not_member(deps, i, user_id),
    do:
      if(deps.memberships.search(user_id, i.network_id),
        do: {:error, {:already_member, i.network_id}},
        else: :ok
      )

  defp actor_available(deps, i) do
    if deps.memberships.search_actor(i.network_id, i.actor_id) ||
         deps.memberships.actor_reserved?(i.network_id, i.actor_id) ||
         Invitations.waiting_called?(deps, i.network_id, i.actor_id, i.actor_id),
       do: {:error, :actor_taken},
       else: :ok
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

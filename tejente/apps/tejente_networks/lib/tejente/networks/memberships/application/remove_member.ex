defmodule Tejente.Networks.Memberships.Application.RemoveMember do
  @moduledoc """
  MB3: a network admin removes a member. The membership goes, the actor name is reserved for ever (history and
  events keep pointing at it), and `MemberRemoved` is published in the same transaction so the core drops
  their subscriptions. The user's next request is refused (`ResolveMember`). The last admin cannot be removed.
  `input`: `actor`, `network`, `actor_id` and, optional, `reason`, kept in the admin log.
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, RoleAssignments}
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.NetworksContracts.MemberRemoved

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn -> remove(deps, network.id.value, caller, input) end)
    end
  end

  defp remove(deps, network, caller, %{actor_id: actor_id} = input) do
    members = deps.memberships.list_locked(network)
    now = Invitations.now(deps)

    with %{} = target <-
           Enum.find(members, &(&1.actor_id == actor_id)) ||
             {:error, {:not_found, :member, actor_id}},
         {:ok, reason} <- Membership.normalize_reason(input[:reason]),
         :ok <- keeps_an_admin(members, target),
         :ok <- keeps_a_role_admin(members, target, caller, now),
         :ok <- deps.memberships.delete(network, target.user_id),
         :ok <- deps.memberships.reserve_actor(network, actor_id),
         :ok <-
           Invitations.log(deps, network, %{
             event: "member.removed",
             by: caller.actor_id,
             on: actor_id,
             reason: reason
           }) do
      deps.event_bus.publish([%MemberRemoved{network_id: network, actor_id: actor_id}])
    end
  end

  defp keeps_a_role_admin(members, target, caller, now) do
    if Membership.active_admin?(target, now) do
      RoleAssignments.keep_admin_on_remove(
        members,
        target,
        [Membership.admin_role()],
        caller,
        now,
        :removing
      )
    else
      :ok
    end
  end

  defp keeps_an_admin(members, target),
    do:
      if(target.admin and Enum.count(members, & &1.admin) <= 1,
        do: {:error, :last_admin},
        else: :ok
      )

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

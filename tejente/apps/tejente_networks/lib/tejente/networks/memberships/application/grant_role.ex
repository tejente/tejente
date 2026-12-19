defmodule Tejente.Networks.Memberships.Application.GrantRole do
  @moduledoc """
  SPRINT-030: an admin grants catalog roles to a member, with an optional future `until` and a `reason`
  (mandatory to grant `role:admin`). The memberships are locked while the rule is checked and the roles
  applied. Idempotent by `request_id` and by role already held: granting a role in force changes nothing.
  Publishes `networks.role.granted.v1` (ids only) and keeps who, when, why and until when in the history.

  `input`: `actor`, `network`, `actor_id`, `roles` (non-empty), optional `until`, `reason`, `request_id`.
  Returns `{:ok, %{actor_id, name, kind, roles, admin}}`.
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, RoleAssignments}
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Domain.Catalog

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn -> grant(deps, network.id.value, caller, input) end)
    end
  end

  defp grant(deps, network, caller, input) do
    members = deps.memberships.list_locked(network)
    now = Invitations.now(deps)

    with %{} = target <-
           Enum.find(members, &(&1.actor_id == input[:actor_id])) ||
             {:error, {:not_found, :member, input[:actor_id]}},
         {:ok, next, granted} <-
           Membership.grant_roles(
             target,
             input[:roles],
             [until: input[:until], reason: input[:reason]],
             now
           ),
         :ok <- Catalog.ensure(deps, network, input[:roles]) do
      case RoleAssignments.replayed(
             deps,
             network,
             input[:request_id],
             "granted",
             target.actor_id,
             hd(input[:roles]),
             caller.actor_id
           ) do
        :replay ->
          {:ok, RoleAssignments.response(target, now)}

        :new ->
          apply_grant(
            deps,
            %{
              network: network,
              caller: caller,
              input: input,
              members: members,
              target: target,
              next: next,
              granted: granted,
              now: now
            }
          )

        {:error, _} = error ->
          error
      end
    end
  end

  defp apply_grant(_deps, %{granted: [], next: next, now: now}),
    do: {:ok, RoleAssignments.response(next, now)}

  defp apply_grant(deps, ctx) do
    %{network: network, caller: caller, input: input, members: members} = ctx
    %{target: target, next: next, granted: granted, now: now} = ctx
    reason = Membership.role_reason(next, hd(granted))

    with :ok <- RoleAssignments.keep_admin_on_grant(members, target, granted, next, now),
         :ok <- deps.memberships.update(next),
         :ok <-
           RoleAssignments.record(deps, network, %{
             actor_id: next.actor_id,
             roles: granted,
             action: "granted",
             by: caller.actor_id,
             reason: reason,
             until_fun: &Membership.role_until(next, &1),
             request_id: input[:request_id],
             at: now
           }),
         :ok <-
           Invitations.log(deps, network, %{
             event: "role.assigned",
             by: caller.actor_id,
             on: next.actor_id,
             reason: reason,
             detail: assigned(next, granted),
             at: now
           }),
         :ok <-
           deps.event_bus.publish(
             RoleAssignments.granted_events(network, next, granted, caller.actor_id) ++
               [RoleAssignments.member_changed(network, next, now)]
           ) do
      {:ok, RoleAssignments.response(next, now)}
    end
  end

  defp assigned(member, roles) do
    case Membership.role_until(member, hd(roles)) do
      nil -> %{"roles" => roles}
      until -> %{"roles" => roles, "until" => DateTime.to_iso8601(until)}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

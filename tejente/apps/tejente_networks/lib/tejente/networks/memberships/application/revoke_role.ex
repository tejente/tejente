defmodule Tejente.Networks.Memberships.Application.RevokeRole do
  @moduledoc """
  SPRINT-030: an admin revokes catalog roles from a member, with an optional `reason`. A role the member
  does not hold changes nothing. Never takes `role:admin` away from the last active admin, nor from oneself
  without another admin that outlasts it (`{:last_admin, :self | :revoking}`). Idempotent by `request_id`.
  Publishes `networks.role.revoked.v1` (ids only) and keeps who, when, why and until when in the history.

  `input`: `actor`, `network`, `actor_id`, `roles` (non-empty), optional `reason`, `request_id`.
  Returns `{:ok, %{actor_id, name, kind, roles, admin}}`.
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, RoleAssignments}
  alias Tejente.Networks.Memberships.Domain.Membership

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn -> revoke(deps, network.id.value, caller, input) end)
    end
  end

  defp revoke(deps, network, caller, input) do
    members = deps.memberships.list_locked(network)
    now = Invitations.now(deps)

    with %{} = target <-
           Enum.find(members, &(&1.actor_id == input[:actor_id])) ||
             {:error, {:not_found, :member, input[:actor_id]}},
         {:ok, reason} <- Membership.normalize_reason(input[:reason]),
         {:ok, next, revoked} <- Membership.revoke_roles(target, input[:roles], now) do
      case RoleAssignments.replayed(
             deps,
             network,
             input[:request_id],
             "revoked",
             target.actor_id,
             hd(input[:roles]),
             caller.actor_id
           ) do
        :replay ->
          {:ok, RoleAssignments.response(target, now)}

        :new ->
          apply_revoke(
            deps,
            %{
              network: network,
              caller: caller,
              input: input,
              members: members,
              target: target,
              next: next,
              revoked: revoked,
              reason: reason,
              now: now
            }
          )

        {:error, _} = error ->
          error
      end
    end
  end

  defp apply_revoke(_deps, %{revoked: [], next: next, now: now}),
    do: {:ok, RoleAssignments.response(next, now)}

  defp apply_revoke(deps, ctx) do
    %{network: network, caller: caller, input: input, members: members} = ctx
    %{target: target, next: next, revoked: revoked, reason: reason, now: now} = ctx

    with :ok <-
           RoleAssignments.keep_admin_on_remove(
             members,
             target,
             revoked,
             caller,
             now,
             :revoking
           ),
         :ok <- deps.memberships.update(next),
         :ok <-
           RoleAssignments.record(deps, network, %{
             actor_id: target.actor_id,
             roles: revoked,
             action: "revoked",
             by: caller.actor_id,
             reason: reason,
             until_fun: &Membership.role_until(target, &1),
             request_id: input[:request_id],
             at: now
           }),
         :ok <-
           Invitations.log(deps, network, %{
             event: "role.unassigned",
             by: caller.actor_id,
             on: target.actor_id,
             reason: reason,
             detail: %{"roles" => revoked},
             at: now
           }),
         :ok <-
           deps.event_bus.publish(
             RoleAssignments.revoked_events(network, next, revoked, caller.actor_id) ++
               [RoleAssignments.member_changed(network, next, now)]
           ) do
      {:ok, RoleAssignments.response(next, now)}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

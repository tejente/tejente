defmodule Tejente.Networks.Memberships.Application.UpdateMember do
  @moduledoc """
  MB2: a network admin changes kind, roles or the admin flag of a member. The actor name never changes. The
  network always keeps an admin (`{:error, :last_admin}`), checked with the memberships locked.

  `input`: `actor`, `network`, `actor_id` (the member) and any of `kind`, `roles` (replaces the list),
  `name` (blank removes it; unique in the network, MB5),
  `add_roles` and `remove_roles` (applied to the current list inside the lock, so two admins adding a role
  at once do not lose the other's), `reason` (required when the change grants `role:admin`).
  `add_roles`/`remove_roles` are ignored when `roles` is given. Role changes keep the assignment history
  and respect the `role:admin` locks (SPRINT-030).
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, RoleAssignments}
  alias Tejente.Networks.Memberships.Domain.Membership

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn -> change(deps, network.id.value, caller, input) end)
    end
  end

  @doc "ON15: whether `name` can be the name of a member (MB5), for who must know before writing anything."
  @spec check_name(term()) :: :ok | {:error, {:invalid, module(), :name}}
  def check_name(name) do
    case Membership.name(name) do
      {:ok, nil} -> {:error, {:invalid, Membership, :name}}
      {:ok, _name} -> :ok
      error -> error
    end
  end

  defp change(deps, network, caller, input) do
    members = deps.memberships.list_locked(network)
    now = Invitations.now(deps)

    with %{} = target <-
           Enum.find(members, &(&1.actor_id == input[:actor_id])) ||
             {:error, {:not_found, :member, input[:actor_id]}},
         {:ok, reason} <- Membership.normalize_reason(input[:reason]),
         {:ok, next, granted, revoked} <- changed(target, input, reason, now),
         {:ok, next} <- named(deps, members, next, input),
         :ok <-
           Invitations.valid_member_fields(deps, network, %{
             actor_id: next.actor_id,
             kind: next.kind,
             roles: next.roles
           }),
         :ok <- keeps_an_admin(members, target, next),
         :ok <-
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
           record_changes(deps, network, %{
             caller: caller,
             target: target,
             next: next,
             granted: granted,
             revoked: revoked,
             reason: reason,
             now: now
           }),
         :ok <- announce(deps, network, next, granted, revoked, caller.actor_id, now),
         :ok <-
           log(deps, network, input, %{
             caller: caller,
             target: target,
             next: next,
             granted: granted,
             revoked: revoked,
             reason: reason,
             now: now
           }) do
      {:ok, RoleAssignments.response(next, now)}
    end
  end

  # Applies `roles` (replaces the list) or `add_roles`/`remove_roles` to the member, preserving the end
  # date and reason of the roles kept. Returns the roles that entered or left in force.
  defp changed(target, input, reason, now) do
    base = %{
      target
      | kind: Map.get(input, :kind, target.kind),
        admin: Map.get(input, :admin, target.admin)
    }

    active = Membership.active_roles(base, now)

    cond do
      Map.has_key?(input, :roles) ->
        Membership.set_roles(base, input[:roles], [reason: reason], now)

      is_list(input[:add_roles] || []) and is_list(input[:remove_roles] || []) ->
        # Start from the roles in force: an expired role not swept yet must not come back as active or
        # permanent when another role is edited (SPRINT-030).
        roles =
          active
          |> Kernel.++(input[:add_roles] || [])
          |> Enum.uniq()
          |> Kernel.--(input[:remove_roles] || [])

        Membership.set_roles(base, roles, [reason: reason], now)

      true ->
        {:error, {:invalid, Membership, :roles}}
    end
  end

  # A name identifies one member: nobody else may be called it, nor already have it as actor id, and neither may
  # who waits since an import (NI11). The name they already have stays theirs.
  defp named(deps, members, next, input) do
    if Map.has_key?(input, :name) do
      with {:ok, name} <- Membership.name(input[:name]),
           false <- name != next.name and taken?(deps, members, next, name) do
        {:ok, %{next | name: name}}
      else
        true -> {:error, :name_taken}
        error -> error
      end
    else
      {:ok, next}
    end
  end

  defp taken?(_deps, _members, _member, nil), do: false

  defp taken?(deps, members, member, name),
    do:
      Enum.any?(members, &(&1.user_id != member.user_id and Membership.called?(&1, name))) or
        Invitations.waiting_called?(deps, member.network_id, name)

  defp record_changes(deps, network, change) do
    %{caller: caller, target: target, next: next, reason: reason, now: now} = change

    with :ok <-
           RoleAssignments.record(deps, network, %{
             actor_id: next.actor_id,
             roles: change.granted,
             action: "granted",
             by: caller.actor_id,
             reason: reason,
             until_fun: &Membership.role_until(next, &1),
             request_id: nil,
             at: now
           }) do
      RoleAssignments.record(deps, network, %{
        actor_id: next.actor_id,
        roles: change.revoked,
        action: "revoked",
        by: caller.actor_id,
        reason: reason,
        until_fun: &Membership.role_until(target, &1),
        request_id: nil,
        at: now
      })
    end
  end

  # One entry per change. The role screen gives or takes single roles through here (`add_roles` or
  # `remove_roles` alone): that is an assignment, not an edit of the member. Field names, never the name itself.
  defp log(deps, network, input, change) do
    case fields_changed(change) do
      [] ->
        :ok

      fields ->
        {event, detail} = entry(input, fields, change)

        Invitations.log(deps, network, %{
          event: event,
          by: change.caller.actor_id,
          on: change.next.actor_id,
          reason: change.reason,
          detail: detail,
          at: change.now
        })
    end
  end

  defp fields_changed(%{target: target, next: next, granted: granted, revoked: revoked}) do
    for {field, changed?} <- [
          {"admin", target.admin != next.admin},
          {"kind", target.kind != next.kind},
          {"name", target.name != next.name},
          {"roles", granted != [] or revoked != []}
        ],
        changed?,
        do: field
  end

  defp entry(input, fields, change) do
    given = Enum.filter([:roles, :kind, :admin, :name], &Map.has_key?(input, &1))

    cond do
      given == [] and fields == ["roles"] and change.revoked == [] ->
        {"role.assigned", %{"roles" => change.granted}}

      given == [] and fields == ["roles"] and change.granted == [] ->
        {"role.unassigned", %{"roles" => change.revoked}}

      true ->
        {"member.updated", updated(fields, change)}
    end
  end

  # the fields that changed, and the new values that are ids or flags
  defp updated(fields, %{next: next} = change) do
    %{"rolesAdded" => change.granted, "rolesRemoved" => change.revoked}
    |> Map.reject(fn {_key, roles} -> roles == [] end)
    |> Map.merge(Map.take(%{"admin" => next.admin, "kind" => to_string(next.kind)}, fields))
    |> Map.put("changed", fields)
  end

  # The other admin screens refresh with it (PubSubRelay); ids only.
  defp announce(deps, network, member, granted, revoked, by, now) do
    deps.event_bus.publish(
      RoleAssignments.granted_events(network, member, granted, by) ++
        RoleAssignments.revoked_events(network, member, revoked, by) ++
        [RoleAssignments.member_changed(network, member, now)]
    )
  end

  defp keeps_an_admin(members, target, next) do
    if target.admin and not next.admin and Enum.count(members, & &1.admin) <= 1,
      do: {:error, :last_admin},
      else: :ok
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end

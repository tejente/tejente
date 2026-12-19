defmodule Tejente.Networks.Memberships.Application.RoleAssignments do
  @moduledoc false
  # Shared steps of the role-assignment use cases (SPRINT-030): the response, idempotent replay by
  # `request_id`, the history writes, the admin-role locks and the events (ids only).
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.NetworksContracts.{MemberChanged, RoleGranted, RoleRevoked}

  @doc "The member as `grant_role`, `revoke_role` and `UpdateMember` answer it, with the roles in force."
  def response(%Membership{} = member, now) do
    %{
      actor_id: member.actor_id,
      name: Membership.display_name(member),
      kind: member.kind,
      roles: Membership.active_roles(member, now),
      admin: member.admin
    }
  end

  @doc """
  `:new` when `request_id` is free, `:replay` when it already did this same change (same action, member,
  role and who asked), or `{:error, :duplicate_request}` when it did something else.
  """
  def replayed(_deps, _network, nil, _action, _actor_id, _role_id, _by), do: :new

  def replayed(deps, network, request_id, action, actor_id, role_id, by) do
    case deps.memberships.assignment_request(network, request_id) do
      nil ->
        :new

      %{action: ^action, actor_id: ^actor_id, role_id: ^role_id, by: ^by} ->
        :replay

      _other ->
        {:error, :duplicate_request}
    end
  end

  @doc """
  Writes one history row per role with who did it, why, until when and when. Only the first row keeps the
  `request_id` (its unique index guards the whole request).
  """
  def record(deps, network, change) do
    change.roles
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {role, index}, :ok ->
      entry = %{
        network_id: network,
        actor_id: change.actor_id,
        role_id: role,
        action: change.action,
        by: change.by,
        reason: change.reason,
        request_id: if(index == 0, do: change.request_id, else: nil),
        at: change.at,
        until: change.until_fun.(role)
      }

      case deps.memberships.record_assignment(entry) do
        :ok -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  @doc "Refuses granting `role:admin` with an end date when no other admin outlasts it."
  def keep_admin_on_grant(members, target, granted, next, now) do
    if Membership.admin_role() in granted and Membership.role_until(next, Membership.admin_role()) do
      until = Membership.role_until(next, Membership.admin_role())

      survivors =
        members
        |> Enum.reject(&(&1.actor_id == target.actor_id))
        |> Enum.filter(&survives_admin?(&1, now, until))

      if survivors == [], do: {:error, {:last_admin, :expiring}}, else: :ok
    else
      :ok
    end
  end

  @doc """
  Refuses taking `role:admin` away when that leaves the network with no admin that outlasts every end date.
  Distinguishes taking it from oneself (`{:last_admin, :self}`), from another member and removing them.
  """
  def keep_admin_on_remove(members, target, removed, %{actor_id: caller_id}, now, kind) do
    if Membership.admin_role() in removed do
      survivors =
        members
        |> Enum.reject(&(&1.actor_id == target.actor_id))
        |> Enum.filter(&Membership.permanent_admin?(&1, now))

      cond do
        survivors != [] -> :ok
        target.actor_id == caller_id -> {:error, {:last_admin, :self}}
        kind == :removing -> {:error, {:last_admin, :removing}}
        true -> {:error, {:last_admin, :revoking}}
      end
    else
      :ok
    end
  end

  defp survives_admin?(%Membership{} = member, now, until) do
    if Membership.role_active?(member, Membership.admin_role(), now) do
      case Membership.role_until(member, Membership.admin_role()) do
        nil -> true
        other -> DateTime.compare(other, until) == :gt
      end
    else
      false
    end
  end

  @doc "`RoleGranted` for each granted role, ids only."
  def granted_events(network, member, roles, by),
    do:
      for(
        role <- roles,
        do: %RoleGranted{
          network_id: network,
          role_id: role,
          actor_id: member.actor_id,
          by: by
        }
      )

  @doc "`RoleRevoked` for each revoked role, ids only."
  def revoked_events(network, member, roles, by),
    do:
      for(
        role <- roles,
        do: %RoleRevoked{
          network_id: network,
          role_id: role,
          actor_id: member.actor_id,
          by: by
        }
      )

  @doc "The `MemberChanged` event the admin screens refresh with; active roles only."
  def member_changed(network, member, now) do
    %MemberChanged{
      network_id: network,
      actor_id: member.actor_id,
      kind: Atom.to_string(member.kind),
      roles: Membership.active_roles(member, now),
      admin: member.admin
    }
  end
end

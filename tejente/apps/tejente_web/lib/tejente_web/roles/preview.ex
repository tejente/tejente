defmodule TejenteWeb.Roles.Preview do
  @moduledoc """
  `role preview` (SPRINT-031): what a change of the role model would do, without applying it. It accepts
  `update_role`, `grant_role`, `revoke_role` and `archive_role`, simulates them on copies of the snapshot
  and compares the effective level of every member in every area with the one calculation of
  `Tejente.Knowledge.Shared.Domain.EffectiveLevel` (SPRINT-029). It also lists the locks that would refuse the
  change (`last_admin`, `admin_role_protected`, `role_in_use`).

  It reads only: it writes no state and publishes no events. The admin flag of the caller is read from the
  membership of the snapshot; only an admin of the network may ask.
  """
  alias Tejente.Knowledge.Shared.Domain.EffectiveLevel
  alias Tejente.Networks.Memberships.Application.RoleAssignments
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Domain.{Matrix, Role}
  alias Tejente.Networks.Settings.Domain.RoleUsage
  alias TejenteWeb.Mcp.AdminErrors
  alias TejenteWeb.Roles.Model

  @doc """
  `input` is the parsed call (`change`, plus `id`/`set`/`unset` or `actorId`/`roles`/`until`/`reason`);
  `caller_id` is the actor id of the admin's membership. Returns
  `{:ok, %{change, gains, losses, locks}}` or `{:error, term}` as `AdminErrors` renders it.
  """
  @spec run(map(), map(), String.t()) :: {:ok, map()} | {:error, term()}
  def run(snapshot, input, caller_id) do
    case Enum.find(snapshot.members, &(&1.actor_id == caller_id)) do
      %{admin: true} ->
        with {:ok, next, locks} <- propose(snapshot, input, caller_id),
             {:ok, before_config} <- Model.config(snapshot),
             {:ok, after_config} <- Model.config(Map.merge(snapshot, next)) do
          areas = Enum.sort_by(snapshot.areas, & &1["id"])
          members = Enum.sort_by(snapshot.members, & &1.actor_id)
          {gains, losses} = changes(before_config, after_config, members, areas)

          {:ok,
           %{
             change: input[:change],
             gains: gains,
             losses: losses,
             locks: Enum.map(locks, &render_lock/1)
           }}
        end

      _other ->
        {:error, {:forbidden, :network_admin}}
    end
  end

  defp render_lock(error) do
    {code, message} = AdminErrors.render(error)
    %{code: code, message: message}
  end

  # -- proposed state (never written) ------------------------------------------

  defp propose(snapshot, %{change: "update_role"} = input, _caller_id) do
    with {:ok, role} <- find_role(snapshot, input[:id]),
         :ok <- active_role(role),
         {:ok, changes} <-
           Matrix.changes(
             snapshot.areas,
             role,
             snapshot.cells,
             snapshot.visibility,
             input[:set] || [],
             input[:unset] || []
           ) do
      {:ok, apply_matrix(snapshot, role.id, changes), []}
    end
  end

  defp propose(snapshot, %{change: "archive_role"} = input, _caller_id) do
    with {:ok, role} <- find_role(snapshot, input[:id]) do
      locks = archive_locks(snapshot, role)

      roles =
        Enum.map(
          snapshot.roles,
          &if(&1.id == role.id, do: archived(role, snapshot.now), else: &1)
        )

      {:ok, Map.put(snapshot, :roles, roles), locks}
    end
  end

  defp propose(snapshot, %{change: "grant_role"} = input, _caller_id) do
    with {:ok, target} <- find_member(snapshot, input[:actor_id]),
         {:ok, next, granted} <-
           Membership.grant_roles(
             target,
             input[:roles] || [],
             [until: input[:until], reason: input[:reason]],
             snapshot.now
           ),
         :ok <- ensure_roles(snapshot, input[:roles] || []) do
      locks =
        case RoleAssignments.keep_admin_on_grant(
               snapshot.members,
               target,
               granted,
               next,
               snapshot.now
             ) do
          :ok -> []
          {:error, error} -> [error]
        end

      {:ok, Map.put(snapshot, :members, replace_member(snapshot.members, next)), locks}
    end
  end

  defp propose(snapshot, %{change: "revoke_role"} = input, caller_id) do
    with {:ok, target} <- find_member(snapshot, input[:actor_id]),
         {:ok, _reason} <- Membership.normalize_reason(input[:reason]),
         {:ok, next, revoked} <-
           Membership.revoke_roles(target, input[:roles] || [], snapshot.now) do
      locks =
        case RoleAssignments.keep_admin_on_remove(
               snapshot.members,
               target,
               revoked,
               %{actor_id: caller_id},
               snapshot.now,
               :revoking
             ) do
          :ok -> []
          {:error, error} -> [error]
        end

      {:ok, Map.put(snapshot, :members, replace_member(snapshot.members, next)), locks}
    end
  end

  defp propose(_snapshot, _input, _caller_id), do: {:error, {:invalid, __MODULE__, :change}}

  defp apply_matrix(snapshot, role_id, %{cells: cell_changes, visibility: visibility_changes}) do
    cells =
      Enum.reduce(cell_changes, snapshot.cells, fn
        {area, nil}, acc -> Map.delete(acc, {role_id, area})
        {area, level}, acc -> Map.put(acc, {role_id, area}, level)
      end)

    visibility =
      Enum.reduce(visibility_changes, snapshot.visibility, fn
        {area, nil}, acc -> Map.delete(acc, area)
        {area, value}, acc -> Map.put(acc, area, value)
      end)

    %{snapshot | cells: cells, visibility: visibility}
  end

  defp archived(role, now) do
    if role.state == :archived, do: role, else: %{role | state: :archived, archived_at: now}
  end

  defp archive_locks(snapshot, role) do
    cond do
      role.id == Membership.admin_role() or role.template == "admin" ->
        [:admin_role_protected]

      role.state == :archived ->
        []

      true ->
        case usage(snapshot, role.id) do
          :unused -> []
          {:role_in_use, _} = error -> [error]
        end
    end
  end

  defp usage(snapshot, role_id) do
    by_area =
      RoleUsage.by_role(snapshot.areas)[role_id] ||
        %{
          owned: [],
          stewarded: [],
          delegated: []
        }

    area_ids =
      snapshot.areas
      |> Enum.map(& &1["id"])
      |> Enum.filter(&(&1 in by_area.owned or &1 in by_area.stewarded or &1 in by_area.delegated))

    members =
      for m <- snapshot.members,
          role_id in Membership.active_roles(m, snapshot.now),
          do: m.actor_id

    invitations =
      for i <- snapshot.invitations, role_id in i.roles, do: i.actor_id

    if members == [] and area_ids == [] and invitations == [] do
      :unused
    else
      {:role_in_use, %{members: members, areas: area_ids, invitations: invitations}}
    end
  end

  defp find_role(snapshot, id) do
    case Role.valid_id?(id) && Enum.find(snapshot.roles, &(&1.id == id)) do
      %Role{} = role -> {:ok, role}
      _ -> {:error, {:not_found, Role, id}}
    end
  end

  defp active_role(%Role{state: :archived, id: id}), do: {:error, {:role_archived, [id]}}
  defp active_role(%Role{}), do: :ok

  defp find_member(snapshot, actor_id) do
    case Enum.find(snapshot.members, &(&1.actor_id == actor_id)) do
      %Membership{} = member -> {:ok, member}
      nil -> {:error, {:not_found, :member, actor_id}}
    end
  end

  defp ensure_roles(snapshot, roles) do
    catalog = Map.new(snapshot.roles, &{&1.id, &1})

    wanted =
      roles
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()

    missing = Enum.reject(wanted, &Map.has_key?(catalog, &1))

    archived =
      Enum.filter(wanted, fn id ->
        case catalog[id] do
          %Role{state: :archived} -> true
          _ -> false
        end
      end)

    cond do
      missing != [] -> {:error, {:role_not_in_catalog, missing}}
      archived != [] -> {:error, {:role_archived, archived}}
      true -> :ok
    end
  end

  defp replace_member(members, next),
    do: Enum.map(members, &if(&1.actor_id == next.actor_id, do: next, else: &1))

  # -- before and after ---------------------------------------------------------

  defp changes(before_config, after_config, members, areas) do
    entries =
      for member <- members,
          area <- areas,
          before_level <- [level(before_config, member.actor_id, area["id"])],
          after_level <- [level(after_config, member.actor_id, area["id"])],
          before_level != after_level do
        entry = %{
          actor_id: member.actor_id,
          kind: Atom.to_string(member.kind),
          area: area["id"],
          before: Model.level_name(before_level),
          after: Model.level_name(after_level)
        }

        {direction(before_level, after_level), entry}
      end

    gains = for {:gain, entry} <- entries, do: entry
    losses = for {:loss, entry} <- entries, do: entry
    {gains, losses}
  end

  defp level(config, actor_id, area_id) do
    with {:ok, actor} <- Map.fetch(config.actors, actor_id),
         %{} = area <- Enum.find(config.areas, &(&1.id == area_id)) do
      EffectiveLevel.level(config, actor, area)
    else
      _ -> nil
    end
  end

  defp direction(before, after_level) do
    rank_before = EffectiveLevel.rank(before)
    if EffectiveLevel.rank(after_level) > rank_before, do: :gain, else: :loss
  end
end

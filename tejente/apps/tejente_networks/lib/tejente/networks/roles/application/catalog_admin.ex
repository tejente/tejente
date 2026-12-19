defmodule Tejente.Networks.Roles.Application.CatalogAdmin do
  @moduledoc false
  # Shared steps of the role use cases: the permission, the admin of the network, the role asked for and
  # what uses a role.
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Application.Permissions
  alias Tejente.Networks.Roles.Domain.{Matrix, Role}
  alias Tejente.Networks.Settings.Domain.{RoleUsage, Settings}
  alias Tejente.Shared.Authorization

  @manage Permissions.fetch!("networks.role.manage")
  @read Permissions.fetch!("networks.role.read")
  @write Permissions.fetch!("networks.role.write")
  @permissions %{manage: @manage, read: @read, write: @write}

  @doc """
  The admin's network and actor id (`{:ok, network, actor_id}`) when the actor holds the permission
  (`:manage`, `:read` or `:write`) and administers the network.
  """
  def admin(input, deps, level) do
    with :ok <- Authorization.authorize(input[:actor], Map.fetch!(@permissions, level)),
         {:ok, network, caller} <- Invitations.admin_of(input, deps),
         do: {:ok, network.id.value, caller.actor_id}
  end

  def settings(deps, network), do: deps.settings.search(network) || Settings.new(network, %{})

  @doc "Keeps in the history of a role who did `action`, why and what changed."
  def record(deps, role, actor_id, action, input, changes) do
    deps.roles.record(%{
      network_id: role.network_id,
      role_id: role.id,
      actor_id: actor_id,
      action: action,
      reason: reason(input[:reason]),
      changes: changes,
      request_id: input[:request_id],
      at: deps.clock.utc_now()
    })
  end

  defp reason(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> String.slice(trimmed, 0, 500)
    end
  end

  defp reason(_), do: nil

  @doc """
  A write repeated with the same `request_id`: `{:replay, role map}`, `:new`, or `{:error, :duplicate_request}`
  when that id already did something else.
  """
  def replayed(deps, network, actions, role_id, request_id) do
    case request_id && deps.roles.request(network, request_id) do
      nil ->
        :new

      %{action: action, role_id: ^role_id} ->
        if action in actions,
          do: replay(deps, network, role_id),
          else: {:error, :duplicate_request}

      _ ->
        {:error, :duplicate_request}
    end
  end

  defp replay(deps, network, role_id) do
    case find(deps, network, role_id) do
      {:ok, role} -> {:replay, to_map(role)}
      error -> error
    end
  end

  @doc "Writes the matrix changes `Matrix.changes/6` accepted."
  def apply_changes(deps, role, %{cells: cells, visibility: visibility}) do
    for {area, level} <- cells,
        do: :ok = deps.roles.put_cell(role.network_id, role.id, area, level)

    for {area, value} <- visibility,
        do: :ok = deps.roles.put_visibility(role.network_id, area, value)

    :ok
  end

  @doc "The matrix changes asked for, checked against what is stored."
  def matrix_changes(deps, role, set, unset) do
    Matrix.changes(
      settings(deps, role.network_id).areas,
      role,
      deps.roles.cells(role.network_id),
      deps.roles.visibility(role.network_id),
      set,
      unset
    )
  end

  @doc "The changes that alter what is stored."
  def effective_changes(deps, role, %{cells: cells, visibility: visibility}) do
    stored = deps.roles.cells(role.network_id)
    seen = deps.roles.visibility(role.network_id)

    %{
      cells: Enum.reject(cells, fn {area, level} -> stored[{role.id, area}] == level end),
      visibility: Enum.reject(visibility, fn {area, value} -> seen[area] == value end)
    }
  end

  @doc "The changes as the history keeps them."
  def described(%{cells: cells, visibility: visibility}) do
    %{}
    |> put_some("levels", for({area, level} <- cells, do: %{"area" => area, "level" => level}))
    |> put_some(
      "visibility",
      for({area, value} <- visibility, do: %{"area" => area, "visibility" => value})
    )
  end

  defp put_some(map, _key, []), do: map
  defp put_some(map, key, list), do: Map.put(map, key, list)

  def find(deps, network, id), do: found(id, &deps.roles.get(network, &1))

  @doc "`find/3` for a change inside a transaction: the role stays locked until it ends."
  def find_locked(deps, network, id), do: found(id, &deps.roles.get_locked(network, &1))

  defp found(id, get) do
    case Role.valid_id?(id) && get.(id) do
      %Role{} = role -> {:ok, role}
      _ -> {:error, {:not_found, Role, id}}
    end
  end

  @doc """
  What uses a role: `%{members: [actor ids], invitations: [actor ids], areas: [%{id, owner, steward, delegated}]}`.
  Invitations are the open ones.
  """
  def usage(deps, network, id) do
    now = deps.clock.utc_now()
    settings = deps.settings.search(network) || Settings.new(network, %{})
    by_area = RoleUsage.by_role(settings.areas)[id] || %{owned: [], stewarded: [], delegated: []}

    area_ids =
      settings.areas
      |> Enum.map(& &1["id"])
      |> Enum.filter(&(&1 in by_area.owned or &1 in by_area.stewarded or &1 in by_area.delegated))

    %{
      members:
        for(
          m <- deps.memberships.list(network),
          id in Membership.active_roles(m, now),
          do: m
        ),
      invitations:
        for(
          i <- deps.invitations.list(network),
          id in i.roles,
          Tejente.Networks.Memberships.Domain.Invitation.open?(i, now),
          do: i.actor_id
        ),
      areas:
        for(
          area <- area_ids,
          do: %{
            id: area,
            owner: area in by_area.owned,
            steward: area in by_area.stewarded,
            delegated: area in by_area.delegated
          }
        )
    }
  end

  @doc "`:ok` when nothing uses the role, or `{:error, {:role_in_use, ...}}` naming what does."
  def unused(%{members: [], areas: [], invitations: []}), do: :ok

  def unused(%{members: members, areas: areas, invitations: invitations}),
    do:
      {:error,
       {:role_in_use,
        %{
          members: Enum.map(members, & &1.actor_id),
          areas: Enum.map(areas, & &1.id),
          invitations: invitations
        }}}

  def to_map(%Role{} = role),
    do: %{id: role.id, name: role.name, description: role.description}
end

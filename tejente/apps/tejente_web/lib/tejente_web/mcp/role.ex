defmodule TejenteWeb.Mcp.Role do
  @moduledoc """
  The `role` tool (RP7, ADR-065): the role cards of a network and their matrix by area, one action per use
  case of `Tejente.Networks.Roles`. `list` and `get` need `networks.role.read`; `create`, `update` and `archive`
  need `networks.role.write`; `assign` and `unassign`, which give and take away roles of a member (SPRINT-040,
  the use cases `GrantRole` and `RevokeRole`), need `networks.member.manage`. The use cases read from the
  membership, on every call, whether the caller administers the network.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Shared.Domain.NetworkConfig
  alias TejenteWeb.Mcp.ToolKit
  alias TejenteWeb.Roles.{Effective, Preview}
  alias TejenteWeb.RolesAdmin

  alias Tejente.Networks.Memberships.Application.{GrantRole, RevokeRole}
  alias Tejente.Networks.Memberships.Application.Permissions, as: MemberPermissions

  alias Tejente.Networks.Roles.Application.{
    AccessModel,
    ArchiveRole,
    CreateRole,
    GetRole,
    ListRoles,
    UpdateRole
  }

  alias Tejente.Networks.Roles.Application.Permissions

  @read Permissions.fetch!("networks.role.read")
  @write Permissions.fetch!("networks.role.write")
  @manage MemberPermissions.fetch!("networks.member.manage")

  # {permission, write?, the fields the action needs}
  @actions %{
    "list" => {@read, false, []},
    "get" => {@read, false, ["id"]},
    "create" => {@write, true, ["requestId", "name"]},
    "update" => {@write, true, ["requestId", "id"]},
    "archive" => {@write, true, ["id", "reason"]},
    "assign" => {@manage, true, ["actorId", "roles"]},
    "unassign" => {@manage, true, ["actorId", "roles"]},
    "effective" => {@read, false, []},
    "preview" => {@read, false, ["change"]}
  }

  @default_limit 20
  @max_limit 100

  @doc "The permissions of which a key needs one to see the tool: reading the cards, or giving roles."
  def visible_with, do: [@read, @manage]

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, spec} ->
        dispatch(args, session, action, spec)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(role has no action "#{action}": action is list, get, create, update, archive, assign, unassign, effective or preview.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :role, "role", ["action"])

  defp dispatch(%{"until" => _}, session, "unassign", _spec),
    do:
      ToolKit.failed(
        session,
        "invalid_input",
        "unassign takes no until: it takes the roles away now. To give them an end date use assign."
      )

  defp dispatch(args, session, action, {permission, write?, required}) do
    required = required ++ extra_required(args)

    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.admin_call(session, args, permission, run(session, action, write?), tool: :role)

      missing ->
        ToolKit.missing(session, :role, action, missing)
    end
  end

  # `preview` dispatches on `change`: which fields its simulation needs depends on it.
  defp extra_required(%{"action" => "preview", "change" => "update_role"}), do: ["id"]
  defp extra_required(%{"action" => "preview", "change" => "archive_role"}), do: ["id"]

  defp extra_required(%{"action" => "preview", "change" => change})
       when change in ["grant_role", "revoke_role"],
       do: ["actorId", "roles"]

  defp extra_required(_args), do: []

  defp run(%{assigns: a}, action, write?) do
    fn actor, network, cmd ->
      if write? and a.network_status != :active do
        {:error, {:network_suspended, network}}
      else
        base = %{actor: acting(action, actor), network: network}
        act(action, base, scoped(cmd, a.member.id), a)
      end
    end
  end

  # the member use cases check their own permission; the role catalog's are built here (`RolesAdmin`)
  defp acting(action, actor) when action in ["assign", "unassign"], do: actor
  defp acting(_action, actor), do: RolesAdmin.acting(actor)

  # a `requestId` belongs to who sends it: nobody reads another's result by reusing one
  defp scoped(%{request_id: id} = cmd, member), do: %{cmd | request_id: "#{member}:#{id}"}
  defp scoped(cmd, _member), do: cmd

  defp act("list", base, cmd, _a) do
    with {:ok, limit} <- limit(cmd),
         {:ok, roles} <- ListRoles.run(base) do
      state = cmd[:state]
      matching = Enum.filter(roles, &(is_nil(state) or &1.state == state))
      {page, rest} = matching |> after_cursor(cmd[:cursor]) |> Enum.split(limit)

      result = %{roles: Enum.map(page, &summary/1), total: length(matching)}

      {:ok, if(rest == [], do: result, else: Map.put(result, :next_cursor, List.last(page).id))}
    end
  end

  defp act("get", base, cmd, _a), do: card(base, cmd.id)

  defp act("create", base, cmd, _a) do
    input =
      base
      |> Map.merge(Map.take(cmd, [:name, :description, :template, :reason, :request_id]))
      |> put_entries(cmd, :matrix)

    with {:ok, role} <- CreateRole.run(input), do: card(base, role.id)
  end

  defp act("update", base, cmd, _a) do
    input =
      base
      |> Map.merge(Map.take(cmd, [:name, :description, :reason, :request_id]))
      |> Map.put(:role_id, cmd.id)
      |> put_entries(cmd, :set)
      |> put_entries(cmd, :unset)

    with {:ok, role} <- UpdateRole.run(input), do: card(base, role.id)
  end

  defp act("archive", base, cmd, _a) do
    input = Map.merge(base, %{role_id: cmd.id, reason: cmd[:reason]})

    with {:ok, role} <- ArchiveRole.run(input), do: card(base, role.id)
  end

  defp act("assign", base, cmd, _a),
    do:
      GrantRole.run(
        Map.merge(base, Map.take(cmd, [:actor_id, :roles, :until, :reason, :request_id]))
      )

  defp act("unassign", base, cmd, _a),
    do: RevokeRole.run(Map.merge(base, Map.take(cmd, [:actor_id, :roles, :reason, :request_id])))

  defp act("effective", base, cmd, a) do
    caller = %{
      member_id: a.member.id,
      key_id: a.actor.id,
      key_kind: a.actor.kind,
      key_ceiling: key_ceiling(a)
    }

    with {:ok, snapshot} <- snapshot(base.network, a) do
      Effective.run(
        snapshot,
        Map.take(cmd, [:actor_id, :area, :limit, :cursor]),
        caller
      )
    end
  end

  defp act("preview", base, cmd, a) do
    input =
      cmd
      |> put_entries(cmd, :set)
      |> put_entries(cmd, :unset)

    with {:ok, snapshot} <- snapshot(base.network, a) do
      Preview.run(snapshot, input, a.member.id)
    end
  end

  # The role model with the access grants of the session's network, so both explain and simulate them.
  # Their end is cut at the clock the access path uses (`knowledge`'s), not at the one of the roles.
  defp snapshot(network, %{deps: %{scope: %{handle: config} = scope, clock: clock}}) do
    %{grants: grants} = NetworkConfig.current(config, clock.now(scope))

    with {:ok, snapshot} <- AccessModel.run(%{network: network}),
         do: {:ok, Map.put(snapshot, :grants, grants)}
  end

  defp key_ceiling(%{deps: %{scope: %{handle: %{key_ceilings: ceilings}}}, member: member}),
    do: Map.get(ceilings, member.id)

  defp key_ceiling(_a), do: nil

  defp card(base, id) do
    with {:ok, page} <- GetRole.run(Map.put(base, :role_id, id)) do
      {:ok,
       Map.merge(page.role, %{
         state: page.card.state,
         template: page.card.template,
         archived_at: page.card.archived_at,
         matrix: page.matrix,
         holders: page.holders,
         owner_of: page.owns,
         history: page.history,
         assignments: page.assignments
       })}
    end
  end

  defp summary(r),
    do: %{
      id: r.id,
      name: r.name,
      description: r.description,
      state: r.state,
      template: r.template,
      people: r.holders,
      areas: r.areas
    }

  # the cursor is the last role of the page before; one that is gone starts again from the top
  defp after_cursor(roles, nil), do: roles

  defp after_cursor(roles, cursor) do
    case Enum.split_while(roles, &(&1.id != cursor)) do
      {_, [_found | rest]} -> rest
      {all, []} -> all
    end
  end

  defp limit(cmd) do
    case cmd[:limit] || @default_limit do
      n when n in 1..@max_limit -> {:ok, n}
      _ -> {:error, DomainError.new(:invalid_input, "limit must be between 1 and #{@max_limit}")}
    end
  end

  defp put_entries(input, cmd, key) do
    case cmd[key] do
      nil -> input
      entries -> Map.put(input, key, Enum.map(entries, &entry/1))
    end
  end

  # the fields of an entry are the ones the schema declares, checked before this
  defp entry(sent), do: Map.new(sent, fn {k, v} -> {String.to_existing_atom(k), v} end)
end

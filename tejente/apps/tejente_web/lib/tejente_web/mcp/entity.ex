defmodule TejenteWeb.Mcp.Entity do
  @moduledoc """
  The `entity` tool (ADR-060): each action is one use case of `Tejente.Knowledge.Entities`. Reading (`get`, `search`,
  `types list`) needs `knowledge.entity.read`; creating, updating and `types declare` or `retire` need
  `knowledge.entity.write`. The visibility of the area, who owns it (declaring and retiring types) and the
  rules of every field stay in the use cases.

  `link`, `unlink`, `merge` and `delete` are writes too. Deleting (SPRINT-023) is for the owner of the area or an
  administrator, with a reason, and cannot be undone; the edge tells the use case whether the caller
  administers, as it does for merging. Merging is for the owner of the area or an administrator of
  the network: the edge tells the use case whether the caller administers (`admin: true`), which never decides
  it. `create` takes `dryRun`.

  A system has no fields of its own: its connection is set in Settings > External systems (ADR-144), and
  `webhookUrl` or `trusted`, which the tool no longer takes, are refused before anything is read.

  `search` may add `worksInProgress`, apart from the entities (ADR-163): only with the switch of the instance on.

  An entity's `type` is
  free text (the name of a declared type), so it travels as `type_name` through the closed input of
  `ToolKit`, which turns every `type` into one of its own words.
  """
  alias Tejente.Knowledge.Entities.Application.{
    Create,
    DeclareType,
    Delete,
    Get,
    Link,
    ListTypes,
    Merge,
    RetireType,
    Search,
    Unlink,
    Update
  }

  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.entity.read")
  @write Permissions.fetch!("knowledge.entity.write")
  @work_read Permissions.fetch!("knowledge.work.read")

  # {use case, permission, write?, the fields the action needs}
  @actions %{
    "create" => {Create, @write, true, ["requestId", "area", "type", "name"]},
    "update" => {Update, @write, true, ["requestId", "id"]},
    "get" => {Get, @read, false, ["id"]},
    "search" => {Search, @read, false, []},
    "link" => {Link, @write, true, ["requestId", "id", "target"]},
    "unlink" => {Unlink, @write, true, ["requestId", "id", "target"]},
    "merge" => {Merge, @write, true, ["requestId", "from", "into", "reason"]},
    "delete" => {Delete, @write, true, ["requestId", "id", "reason"]}
  }

  @ops %{
    "list" => {ListTypes, @read, false, []},
    "declare" => {DeclareType, @write, true, ["requestId", "area", "name", "kind"]},
    "retire" => {RetireType, @write, true, ["requestId", "area", "name"]}
  }

  def read_permission, do: @read
  def write_permission, do: @write

  def call(%{"action" => "types"} = args, session) do
    case args do
      %{"op" => op} when is_map_key(@ops, op) ->
        dispatch(args, session, "types #{op}", Map.fetch!(@ops, op))

      %{"op" => op} ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(types has no op "#{op}": op is list, declare or retire.)
        )

      _ ->
        ToolKit.missing(session, :entity, "types", ["op"])
    end
  end

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, spec} ->
        dispatch(args, session, action, spec)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(entity has no action "#{action}": action is search, get, create, update, link, unlink, merge, delete or types.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :entity, "entity", ["action"])

  defp dispatch(args, session, name, {use_case, permission, write?, required}) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, closed_input(args), run(session, use_case),
          permission: permission,
          write: write?,
          tool: :entity,
          input: args
        )

      missing ->
        ToolKit.missing(session, :entity, name, missing)
    end
  end

  # What `ToolKit` converts: without the selectors, and with the entity's `type` under a name that is no enum.
  defp closed_input(args) do
    args
    |> Map.drop(["action", "op"])
    |> Map.new(fn
      {"type", name} -> {"type_name", name}
      other -> other
    end)
  end

  defp run(session, use_case) do
    opts = options(session, use_case)

    fn d, actor, cmd ->
      {name, cmd} = Map.pop(cmd, :type_name)
      cmd = if name, do: Map.put(cmd, :type, name), else: cmd
      with {:ok, result} <- use_case.run(d, actor, cmd, opts), do: {:ok, readable(result)}
    end
  end

  # The works in progress about the name come only to a key that may read works (EN37), and never the one it holds.
  defp options(session, Search),
    do: %{works: ToolKit.allowed?(session, @work_read), key_id: session.assigns.actor.id}

  defp options(session, _use_case), do: %{admin: session.assigns[:member_admin] == true}

  # The names of the fields that changed, and in the history, as the tool says them: camel case.
  defp readable(%{changed: changed} = result),
    do: %{result | changed: Enum.map(changed, &camel/1)}

  defp readable(%{history: history} = result),
    do: %{result | history: Enum.map(history, &readable_entry/1)}

  defp readable(result), do: result

  defp readable_entry(%{detail: %{fields: fields} = detail} = entry),
    do: %{entry | detail: %{detail | fields: Enum.map(fields, &camel/1)}}

  defp readable_entry(entry), do: entry

  defp camel(field) do
    [first | rest] = field |> to_string() |> String.split("_")
    first <> Enum.map_join(rest, &String.capitalize/1)
  end
end

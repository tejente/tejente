defmodule TejenteWeb.Mcp.Pointer do
  @moduledoc """
  The `pointer` tool (ADR-061): each action is one use case of `Tejente.Knowledge.Pointers`. Reading (`get`, `search`) needs
  `knowledge.pointer.read`; `create` (which proposes), `update`, `revise`, `verify`, and `link`, `unlink` and
  `retire` (only the owner of the area) need `knowledge.pointer.write`. The
  visibility of the area and of the destination entity, who may see a pointer that is not approved and the rules of
  every field stay in the use cases. Approving or rejecting a pointer or a change of its instructions is not here: it
  is `decide`, with the id of the pointer (`pointer_…`) or of the revision (`ptrr_…`).
  """
  alias Tejente.Knowledge.Pointers.Application.{
    Get,
    Link,
    Propose,
    Retire,
    Revise,
    Search,
    Unlink,
    Update,
    Verify
  }

  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.pointer.read")
  @write Permissions.fetch!("knowledge.pointer.write")

  # {use case, permission, write?, the fields the action needs}
  @actions %{
    "create" =>
      {Propose, @write, true, ["requestId", "area", "name", "description", "destination"]},
    "update" => {Update, @write, true, ["requestId", "id"]},
    "revise" => {Revise, @write, true, ["requestId", "id"]},
    "link" => {Link, @write, true, ["requestId", "id", "target", "useNote"]},
    "unlink" => {Unlink, @write, true, ["requestId", "id", "target"]},
    "retire" => {Retire, @write, true, ["requestId", "id", "reason"]},
    "verify" => {Verify, @write, true, ["requestId", "id", "outcome"]},
    "get" => {Get, @read, false, ["id"]},
    "search" => {Search, @read, false, []}
  }

  def read_permission, do: @read
  def write_permission, do: @write

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, spec} ->
        dispatch(args, session, action, spec)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(pointer has no action "#{action}": action is create, get, search, update, revise, link, unlink or retire, or verify.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :pointer, "pointer", ["action"])

  defp dispatch(args, session, name, {use_case, permission, write?, required}) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(use_case),
          permission: permission,
          write: write?,
          tool: :pointer,
          input: args
        )

      missing ->
        ToolKit.missing(session, :pointer, name, missing)
    end
  end

  defp run(use_case) do
    fn d, actor, cmd ->
      with {:ok, result} <- use_case.run(d, actor, cmd, %{}), do: {:ok, readable(result)}
    end
  end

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

defmodule TejenteWeb.Mcp.Work do
  @moduledoc """
  The `work` tool (request 17): each action is one use case of `Tejente.Knowledge.Work`. Reading needs
  `knowledge.work.read` and changing `knowledge.work.write`; the area's visibility and the rules of who may
  change what stay in the use cases. The calling key is given to them so the handoffs that assigning sends
  go out as that key.
  """
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Work.Application.{Close, Create, Get, Search, Update}
  alias TejenteWeb.Mcp.{Handoff, ToolKit}

  @read Permissions.fetch!("knowledge.work.read")
  @write Permissions.fetch!("knowledge.work.write")

  @actions %{
    "create" => {Create, @write, true, ["requestId", "area", "title"]},
    "update" => {Update, @write, true, ["requestId", "id"]},
    "close" => {Close, @write, true, ["requestId", "id", "outcome", "reason"]},
    "get" => {Get, @read, false, ["id"]},
    "search" => {Search, @read, false, []}
  }

  def read_permission, do: @read

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, {use_case, permission, write?, required}} ->
        call(args, session, action, use_case, permission, write?, required)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(work has no action "#{action}": action is create, search, get, update or close.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :work, "work", ["action"])

  defp call(args, session, action, use_case, permission, write?, required) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(session, use_case),
          permission: permission,
          write: write?,
          tool: :work,
          input: args
        )

      missing ->
        ToolKit.missing(session, :work, action, missing)
    end
  end

  defp run(session, use_case) do
    fn d, actor, cmd ->
      with {:ok, result} <- use_case.run(d, actor, cmd, Handoff.options(session)),
           do: {:ok, readable(result)}
    end
  end

  # A handoff that did not go out says why, as words and not as a tuple.
  defp readable(%{handoffs: handoffs} = result),
    do: %{result | handoffs: Enum.map(handoffs, &handoff/1)}

  defp readable(result), do: result

  defp handoff(%{to: to, status: {:failed, code}}), do: %{to: to, status: :failed, error: code}
  defp handoff(handoff), do: handoff
end

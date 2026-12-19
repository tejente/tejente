defmodule TejenteWeb.Mcp.Skill do
  @moduledoc """
  The `skill` tool (ADR-058): each action is one use case of `Tejente.Knowledge.Skills`. Reading (`list`, `get`,
  `install`) needs `knowledge.skill.read`; publishing, `report`, `retire`, `archive` and `reactivate` need `knowledge.skill.write` (a
  report has no permission of its own); the visibility of the area and the rules of who reviews a version, who
  retires and who counts stay in the use cases. Approving or rejecting a version is not here: it is
  `decide`, with the id of the version. The calling key goes to the use case so the download for review and
  the package in custody say which key did it.
  """
  alias Tejente.Knowledge.Shared.Application.Permissions

  alias Tejente.Knowledge.Skills.Application.{
    Archive,
    Get,
    Install,
    List,
    Publish,
    Reactivate,
    Report,
    Retire
  }

  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.skill.read")
  @write Permissions.fetch!("knowledge.skill.write")

  @actions %{
    "publish" => {Publish, @write, true, ["requestId", "area", "name", "version"]},
    "list" => {List, @read, false, []},
    "get" => {Get, @read, false, []},
    "install" => {Install, @read, false, []},
    "report" => {Report, @write, false, ["version"]},
    "retire" => {Retire, @write, true, ["requestId", "version", "reason"]},
    "archive" => {Archive, @write, true, ["requestId"]},
    "reactivate" => {Reactivate, @write, true, ["requestId"]}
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
          ~s(skill has no action "#{action}": action is publish, list, get, install, report, retire, archive or reactivate.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :skill, "skill", ["action"])

  defp call(args, session, action, use_case, permission, write?, required) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(session, use_case),
          permission: permission,
          write: write?,
          tool: :skill,
          input: args
        )

      missing ->
        ToolKit.missing(session, :skill, action, missing)
    end
  end

  defp run(session, use_case) do
    %{actor: key} = session.assigns
    opts = %{key: key.label || "web", key_id: key.id}
    fn d, actor, cmd -> use_case.run(d, actor, cmd, opts) end
  end
end

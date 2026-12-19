defmodule TejenteWeb.Mcp.Workflow do
  @moduledoc """
  The `workflow` tool (ADR-080): the template of phases of an area, one action per use case of
  `Tejente.Knowledge.Workflows`. `get` and `list` need `knowledge.workflow.read`; `create`, `update` and
  `archive` (only the owner of the area) need `knowledge.workflow.write`. The visibility of the area, who may
  see a version that is not approved and the rules of the phases stay in the use cases. Approving or rejecting
  a version is not here: it is `decide`, with the id of the version (`wfv_…`).
  """
  alias Tejente.Knowledge.Shared.Application.Permissions

  alias Tejente.Knowledge.Workflows.Application.{
    Archive,
    Get,
    ListWorkflows,
    Propose,
    Revise
  }

  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.workflow.read")
  @write Permissions.fetch!("knowledge.workflow.write")

  # {use case, permission, write?, the fields the action needs}
  @actions %{
    "create" => {Propose, @write, true, ["requestId", "area", "name", "phases"]},
    "update" => {Revise, @write, true, ["requestId", "id"]},
    "archive" => {Archive, @write, true, ["requestId", "id", "reason"]},
    "get" => {Get, @read, false, []},
    "list" => {ListWorkflows, @read, false, []}
  }

  def read_permission, do: @read

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, spec} ->
        dispatch(args, session, action, spec)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(workflow has no action "#{action}": action is list, get, create, update or archive.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :workflow, "workflow", ["action"])

  defp dispatch(args, session, name, {use_case, permission, write?, required}) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), &use_case.run/3,
          permission: permission,
          write: write?,
          tool: :workflow,
          input: args
        )

      missing ->
        ToolKit.missing(session, :workflow, name, missing)
    end
  end
end

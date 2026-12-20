defmodule TejenteWeb.Mcp.Workflow do
  @moduledoc """
  The `workflow` tool (ADR-080): the template of phases of an area, one action per use case of
  `Tejente.Knowledge.Workflows`. `get` and `list` need `knowledge.workflow.read`; `create`, `update` and
  `archive` (only the owner of the area) need `knowledge.workflow.write`. The visibility of the area, who may
  see a version that is not approved and the rules of the phases stay in the use cases. Approving or rejecting
  a version is not here: it is `decide`, with the id of the version (`wfv_…`).

  The `case-*` actions and `status` (ADR-081, ADR-087) run `Tejente.Knowledge.Cases`: they also show or create works, so
  they need `knowledge.work.read` or `knowledge.work.write` besides `knowledge.workflow.read`.

  `diagram` and `case-diagram` (ADR-090) answer a picture of a workflow or a case (`TejenteWeb.Diagrams`),
  with the permissions of `get` and `case-get`.
  """
  alias Tejente.Knowledge.Cases.Application.{Attach, Cancel, Resume, Search, Start, Status}
  alias Tejente.Knowledge.Cases.Application.Get, as: CaseGet
  alias Tejente.Knowledge.Shared.Application.Permissions

  alias Tejente.Knowledge.Workflows.Application.{
    Archive,
    Get,
    ListWorkflows,
    Propose,
    Revise
  }

  alias TejenteWeb.Diagrams
  alias TejenteWeb.Mcp.{Handoff, ToolKit}

  @read Permissions.fetch!("knowledge.workflow.read")
  @write Permissions.fetch!("knowledge.workflow.write")

  @work_read Permissions.fetch!("knowledge.work.read")
  @work_write Permissions.fetch!("knowledge.work.write")

  # {use case, permissions, write?, the fields the action needs}
  @cases %{
    "case-start" => {Start, [@read, @work_write], true, ["requestId", "name"]},
    "case-attach" => {Attach, [@read, @work_write], true, ["requestId", "id", "target"]},
    "case-cancel" => {Cancel, [@read, @work_write], true, ["requestId", "id", "reason"]},
    "case-resume" => {Resume, [@read, @work_write], true, ["requestId", "id"]},
    "case-get" => {CaseGet, [@read, @work_read], false, ["id"]},
    "case-search" => {Search, [@read, @work_read], false, []},
    "status" => {Status, [@read, @work_read], false, []}
  }

  # {use case, permission, write?, the fields the action needs}
  @actions %{
    "create" => {Propose, @write, true, ["requestId", "area", "name", "phases"]},
    "update" => {Revise, @write, true, ["requestId", "id"]},
    "archive" => {Archive, @write, true, ["requestId", "id", "reason"]},
    "get" => {Get, @read, false, []},
    "list" => {ListWorkflows, @read, false, []}
  }

  # {kind of picture, the fields the action needs} (DG1, DG2)
  @diagrams %{"diagram" => {:workflow, []}, "case-diagram" => {:case, ["id"]}}

  def read_permission, do: @read

  def call(%{"action" => action} = args, session) when is_map_key(@diagrams, action),
    do: diagram_call(args, session, action, Map.fetch!(@diagrams, action))

  def call(%{"action" => action} = args, session) when is_map_key(@cases, action),
    do: case_call(args, session, action, Map.fetch!(@cases, action))

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, spec} ->
        dispatch(args, session, action, spec)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(workflow has no action "#{action}": action is list, get, create, update, archive, ) <>
            "case-start, case-search, case-get, case-attach, case-resume, case-cancel, status, " <>
            "diagram or case-diagram."
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :workflow, "workflow", ["action"])

  defp diagram_call(args, session, name, {kind, required}) do
    missing = Enum.reject(required, &Map.has_key?(args, &1))
    permissions = Diagrams.permissions(kind)

    cond do
      permission = Enum.find(permissions, &(not ToolKit.allowed?(session, &1))) ->
        ToolKit.forbidden(session, permission)

      missing != [] ->
        ToolKit.missing(session, :workflow, name, missing)

      true ->
        ToolKit.call(session, Map.delete(args, "action"), &draw(session, kind, &1, &2, &3),
          tool: :workflow,
          input: args,
          reply: &picture/1
        )
    end
  end

  defp draw(session, kind, deps, actor_id, cmd) do
    %{actor: actor, network: network} = session.assigns
    drawing = %{deps: deps, member_id: actor_id, actor: actor, network: network}
    language = Map.get(cmd, :language, "en")

    with {:ok, %{png: png, id: id}} <- Diagrams.picture(drawing, kind, cmd, language) do
      {url, expires_at} = Diagrams.link(drawing, kind, id, language)
      {:ok, %{png: png, url: url, expires_at: expires_at}}
    end
  end

  # image and link, and no structured content: a client that shows that would leave the image out
  defp picture(%{png: png, url: url, expires_at: expires_at}) do
    link = %{url: url, expiresAt: DateTime.to_iso8601(expires_at)}

    %{
      content: [
        %{type: :text, text: JSON.encode!(link)},
        %{type: :image, data: Base.encode64(png), mimeType: "image/png"}
      ]
    }
  end

  defp case_call(args, session, name, {use_case, permissions, write?, required}) do
    missing = Enum.reject(required, &Map.has_key?(args, &1))

    cond do
      permission = Enum.find(permissions, &(not ToolKit.allowed?(session, &1))) ->
        ToolKit.forbidden(session, permission)

      missing != [] ->
        ToolKit.missing(session, :workflow, name, missing)

      true ->
        ToolKit.call(session, Map.delete(args, "action"), run(session, use_case),
          write: write?,
          tool: :workflow,
          input: args
        )
    end
  end

  # the handoff of the work they open goes out as the calling key
  defp run(session, use_case) when use_case in [Start, Resume],
    do: fn d, actor, cmd -> readable(use_case.run(d, actor, cmd, Handoff.options(session))) end

  defp run(_session, use_case), do: &use_case.run/3

  defp readable({:ok, %{handoffs: handoffs} = result}) do
    handoffs =
      Enum.map(handoffs, fn
        %{to: to, status: {:failed, code}} -> %{to: to, status: :failed, error: code}
        handoff -> handoff
      end)

    {:ok, %{result | handoffs: handoffs}}
  end

  # an error, or a case already resumed, which sends no handoff
  defp readable(other), do: other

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

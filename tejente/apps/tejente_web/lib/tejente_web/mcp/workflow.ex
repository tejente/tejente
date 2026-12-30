defmodule TejenteWeb.Mcp.Workflow do
  @moduledoc """
  The `workflow` tool (ADR-080): the template of phases of an area, one action per use case of
  `Tejente.Knowledge.Workflows`. `get` and `list` need `knowledge.workflow.read`; `create`, `update` and
  `archive` (only the owner of the area) need `knowledge.workflow.write`. `systems` lists, with
  `knowledge.workflow.read`, the external systems a workflow of an area may tell, by id and name only
  (ADR-142). The visibility of the area, who may
  see a version that is not approved and the rules of the phases stay in the use cases. Approving or rejecting
  a version is not here: it is `decide`, with the id of the version (`wfv_…`).

  The `case-*` actions, `status` and `phase-times` (ADR-081, ADR-082, ADR-087) run `Tejente.Knowledge.Cases`: they also show or create works, so
  they need `knowledge.work.read` or `knowledge.work.write` besides `knowledge.workflow.read`.

  `subscribe`, `subscriptions`, `subscription` and `unsubscribe` (ADR-125) run `Tejente.Knowledge.Follows`,
  always for the person of the key. They need `knowledge.workflow.read`, `knowledge.work.read` and
  `knowledge.claim.subscribe`.

  `diagram` and `case-diagram` (ADR-090) answer a picture of a workflow or a case (`TejenteWeb.Diagrams`),
  with the permissions of `get` and `case-get`.
  """
  alias Tejente.Knowledge.Cases.Application.{
    Attach,
    Cancel,
    Detach,
    PhaseTimes,
    Resume,
    Search,
    Start,
    Status,
    Upgrade
  }

  alias Tejente.Knowledge.Cases.Application.Get, as: CaseGet
  alias Tejente.Knowledge.ExternalSystems.Application.Reissue
  alias Tejente.Knowledge.Follows.Application.{GetFollow, ListFollows, Subscribe, Unsubscribe}
  alias Tejente.Knowledge.Shared.Application.Permissions

  alias Tejente.Knowledge.Workflows.Application.{
    Archive,
    Get,
    ListWorkflows,
    Propose,
    Revise,
    Systems
  }

  alias TejenteWeb.Diagrams
  alias TejenteWeb.Mcp.{Handoff, Picture, Submitted, ToolKit}

  @read Permissions.fetch!("knowledge.workflow.read")
  @write Permissions.fetch!("knowledge.workflow.write")

  @work_read Permissions.fetch!("knowledge.work.read")
  @work_write Permissions.fetch!("knowledge.work.write")
  @subscribe Permissions.fetch!("knowledge.claim.subscribe")

  # {use case, write?, the fields the action needs}
  @follows %{
    "subscribe" => {Subscribe, true, ["requestId", "events"]},
    "subscriptions" => {ListFollows, false, []},
    "subscription" => {GetFollow, false, ["id"]},
    "unsubscribe" => {Unsubscribe, true, ["requestId", "id"]}
  }

  # {use case, permissions, write?, the fields the action needs}
  @cases %{
    "case-start" => {Start, [@read, @work_write], true, ["requestId", "name"]},
    "case-attach" => {Attach, [@read, @work_write], true, ["requestId", "id", "target"]},
    "case-detach" => {Detach, [@read, @work_write], true, ["requestId", "id", "target"]},
    "case-cancel" => {Cancel, [@read, @work_write], true, ["requestId", "id", "reason"]},
    "case-resume" => {Resume, [@read, @work_write], true, ["requestId", "id"]},
    "case-resend" => {Reissue, [@read, @work_write], true, ["requestId", "id"]},
    "case-upgrade" => {Upgrade, [@read, @work_write], true, ["requestId"]},
    "case-get" => {CaseGet, [@read, @work_read], false, ["id"]},
    "case-search" => {Search, [@read, @work_read], false, []},
    "status" => {Status, [@read, @work_read], false, []},
    "phase-times" => {PhaseTimes, [@read, @work_read], false, []}
  }

  # {use case, permission, write?, the fields the action needs}
  @actions %{
    "create" => {Propose, @write, true, ["requestId", "area", "name", "phases"]},
    "update" => {Revise, @write, true, ["requestId", "id"]},
    "archive" => {Archive, @write, true, ["requestId", "id", "reason"]},
    "get" => {Get, @read, false, []},
    "list" => {ListWorkflows, @read, false, []},
    "systems" => {Systems, @read, false, ["area"]}
  }

  # {kind of picture, the fields the action needs} (DG1, DG2)
  @diagrams %{"diagram" => {:workflow, []}, "case-diagram" => {:case, ["id"]}}

  def read_permission, do: @read

  def call(%{"action" => action} = args, session) when is_map_key(@diagrams, action),
    do: diagram_call(args, session, action, Map.fetch!(@diagrams, action))

  def call(%{"action" => action} = args, session) when is_map_key(@cases, action),
    do: case_call(args, session, action, Map.fetch!(@cases, action))

  def call(%{"action" => action} = args, session) when is_map_key(@follows, action),
    do: follow_call(args, session, action, Map.fetch!(@follows, action))

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, spec} ->
        dispatch(args, session, action, spec)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(workflow has no action "#{action}": action is list, get, create, update, archive, systems, ) <>
            "case-start, case-search, case-get, case-attach, case-detach, case-resume, case-resend, case-upgrade, case-cancel, " <>
            "status, phase-times, " <>
            "diagram, case-diagram, subscribe, subscriptions, subscription or unsubscribe."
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
        Picture.call(args, session, :workflow, kind)
    end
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

  defp follow_call(args, session, name, {use_case, write?, required}) do
    # `subscription` with `events` writes: it replaces the list
    replaces? = name == "subscription" and Map.has_key?(args, "events")
    required = if replaces?, do: ["requestId" | required], else: required
    missing = Enum.reject(required, &Map.has_key?(args, &1))

    cond do
      permission =
          Enum.find([@read, @work_read, @subscribe], &(not ToolKit.allowed?(session, &1))) ->
        ToolKit.forbidden(session, permission)

      missing != [] ->
        ToolKit.missing(session, :workflow, name, missing)

      true ->
        ToolKit.call(session, Map.delete(args, "action"), &use_case.run/3,
          write: write? or replaces?,
          tool: :workflow,
          input: args
        )
    end
  end

  # the handoffs of the works they open or hand over go out as the calling key
  defp run(session, use_case) when use_case in [Start, Resume, Upgrade],
    do: fn d, actor, cmd -> readable(use_case.run(d, actor, cmd, Handoff.options(session))) end

  # the titles of what hangs are those of the types the key may read (WF72)
  defp run(session, CaseGet) do
    titled = Diagrams.titled(%{actor: session.assigns.actor})
    network = session.assigns.network

    fn d, actor, cmd ->
      with {:ok, found} <- CaseGet.run(d, actor, Map.put(cmd, :with_titles, titled)),
           do: {:ok, Submitted.address(found, network)}
    end
  end

  defp run(_session, use_case), do: &use_case.run/3

  defp readable({:ok, %{cases: cases} = result}),
    do: {:ok, %{result | cases: Enum.map(cases, &told/1)}}

  defp readable({:ok, %{handoffs: _} = result}), do: {:ok, told(result)}

  # an error, or a case already resumed, which sends no handoff
  defp readable(other), do: other

  defp told(%{handoffs: handoffs} = result) do
    handoffs =
      Enum.map(handoffs, fn
        %{to: to, status: {:failed, code}} -> %{to: to, status: :failed, error: code}
        handoff -> handoff
      end)

    %{result | handoffs: handoffs}
  end

  defp told(result), do: result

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

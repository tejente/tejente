defmodule Tejente.Knowledge.Workflows.Application.Decision do
  @moduledoc """
  What `decide` does with a version of a workflow (`wfv_…`, WF1, WF2, WF6): `approve` or `reject` (a
  reason is required), one by one, by the owner of the area. Approving makes it the one that rules;
  rejecting leaves what ruled, and closes a workflow that never had one. A version the actor does not
  see is `not_found`.

  `run(deps, ctx, cmd, id)` returns the effects, as `decide` lists them.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Workflows.Application.Support
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}

  @doc "The area of a version and whether `actor` sees it, or nil when there is none."
  def target(%Deps{} = d, id) do
    with %{} = version <- d.workflows.get_version(d.scope, id),
         do: {version.area, &(seen(d, &1, version) != nil)}
  end

  defp seen(d, actor, version) do
    with {_, _} = found <- Support.seen(d, actor, version.workflow_id, d.scope),
         true <- Support.version_seen?(d, actor, version) do
      found
    else
      _ -> nil
    end
  end

  @spec run(Deps.t(), Context.t(), map(), String.t()) :: [String.t()]
  def run(%Deps{} = d, ctx, cmd, id) do
    version = d.workflows.get_version(d.scope, id)

    if is_nil(version) or is_nil(seen(d, ctx.actor, version)),
      do: Context.fail!(:not_found, "Workflow version #{id} not found")

    :ok = Context.authorize(d, ctx.actor, version.area, Atom.to_string(cmd.action))
    act(cmd.action, d, ctx, cmd, version)
  end

  defp act(:approve, d, ctx, _cmd, version) do
    in_area(d, version, fn tx, workflow, current ->
      at = Context.now(d)
      active = Context.ok!(Workflow.activate(workflow, at))
      approved = Context.ok!(WorkflowVersion.approve(current, ctx.actor.id, at))
      :ok = d.workflows.save(tx, active)
      :ok = d.workflows.save_version(tx, approved)
      event = Support.emit(ctx, tx, "WorkflowApproved", active, data(approved))

      Context.notify(
        ctx,
        tx,
        approved.author,
        event,
        "Your version #{approved.number} of workflow #{approved.name} (#{active.id}) was approved"
      )

      ["#{approved.id} approved (version #{approved.number} of #{active.id})"] ++
        behind(d, approved)
    end)
  end

  defp act(:reject, d, ctx, cmd, version) do
    reason = String.trim(cmd[:reason] || "")
    if reason == "", do: Context.fail!(:reason_required, ~s("reject" requires a reason))

    in_area(d, version, fn tx, workflow, current ->
      at = Context.now(d)
      refused = Context.ok!(Workflow.refuse(workflow, at))
      rejected = Context.ok!(WorkflowVersion.reject(current, ctx.actor.id, at, reason))
      :ok = d.workflows.save(tx, refused)
      :ok = d.workflows.save_version(tx, rejected)

      event =
        Support.emit(
          ctx,
          tx,
          "WorkflowRejected",
          refused,
          Map.put(data(rejected), :reason, reason)
        )

      Context.notify(
        ctx,
        tx,
        rejected.author,
        event,
        "Your version #{rejected.number} of workflow #{rejected.name} (#{refused.id}) was rejected: #{reason}"
      )

      ["#{rejected.id} rejected (#{refused.id} stays as it was)"]
    end)
  end

  defp act(action, _d, _ctx, _cmd, _version),
    do:
      Context.fail!(
        :invalid_action,
        ~s["#{action}" does not apply to a workflow version (use approve or reject)]
      )

  # who approves is told how many open cases of the area still follow an earlier version (WF66)
  defp behind(d, approved) do
    open = d.cases.list(d.scope, %{areas: [approved.area], states: [:open]})

    case Enum.count(
           open,
           &(&1.workflow_id == approved.workflow_id and &1.version < approved.number)
         ) do
      0 ->
        []

      n ->
        [
          "#{n} open #{if n == 1, do: "case follows", else: "cases follow"} an earlier version: " <>
            "move them with workflow case-upgrade"
        ]
    end
  end

  # read again under the lock of the area
  defp in_area(d, version, fun) do
    d.uow.in_area(d.scope, version.area, fn tx ->
      workflow = d.workflows.get(tx, version.workflow_id)
      fun.(tx, workflow, d.workflows.get_version(tx, version.id))
    end)
  end

  defp data(v), do: %{name: v.name, version_id: v.id, version: v.number}
end

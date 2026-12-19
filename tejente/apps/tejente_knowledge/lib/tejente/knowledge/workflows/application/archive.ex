defmodule Tejente.Knowledge.Workflows.Application.Archive do
  @moduledoc """
  workflow archive (WF7): the owner of the area puts the template away, with a reason; the version
  that waited, if any, is rejected with it. The area is free for another one.

  `cmd`: `request_id`, `id`, `reason`. Returns `{:ok, %{workflow_id, state, area}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> archive(d, actor_id, cmd) end)

  defp archive(d, actor_id, cmd) do
    key = Context.idempotency_key("workflow_archive", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> archive_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp archive_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {workflow, _} = Support.visible!(d, actor, cmd[:id], d.scope)

    if not Support.approver?(d, actor, workflow.area),
      do:
        Context.fail!(
          :forbidden,
          "Only the owner of area #{workflow.area} archives its workflow; ask the owner"
        )

    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, workflow.area, fn tx ->
      {current, versions} = Support.visible!(d, actor, workflow.id, tx)
      at = Context.now(d)
      archived = Context.ok!(Workflow.archive(current, actor.id, cmd[:reason], at))
      :ok = d.workflows.save(tx, archived)
      event = Support.emit(ctx, tx, "WorkflowArchived", archived, %{reason: archived.reason})
      waiting = WorkflowVersion.pending(versions)
      :ok = drop(d, ctx, tx, waiting, archived, event, at)

      result = %{workflow_id: archived.id, state: archived.state, area: archived.area}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp drop(_d, _ctx, _tx, nil, _workflow, _event, _at), do: :ok

  defp drop(d, ctx, tx, waiting, workflow, event, at) do
    why = "The workflow was archived: #{workflow.reason}"

    rejected =
      Context.ok!(WorkflowVersion.reject(waiting, ctx.actor.id, at, String.slice(why, 0, 1000)))

    :ok = d.workflows.save_version(tx, rejected)

    Context.notify(
      ctx,
      tx,
      rejected.author,
      event,
      "Your version #{rejected.number} of workflow #{rejected.name} (#{workflow.id}) is not decided: #{why}"
    )
  end
end

defmodule Tejente.Knowledge.Workflows.Application.Propose do
  @moduledoc """
  workflow create (WF1, WF4): the template of an area that has none, with its first version
  `pending`. It serves nobody until the owner approves that version with `decide`.

  `cmd`: `request_id`, `area`, `name`, `description`, `phases` (see `Workflows.Domain.Phase`) and `notifies`
  (see `Workflows.Domain.WorkflowVersion`).
  Returns `{:ok, %{workflow_id, version_id, version, state, area, name}}`; repeating the
  `request_id` answers the same and creates nothing.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> propose(d, actor_id, cmd) end)

  defp propose(d, actor_id, cmd) do
    key = Context.idempotency_key("workflow_create", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> propose_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp propose_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = Support.area!(d, actor, cmd[:area])
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :propose)
    at = Context.now(d)

    workflow =
      Workflow.propose(%{
        id: Context.next_id(d, "workflow"),
        area: area.id,
        by: actor.id,
        at: at
      })

    phases = Support.phases!(d, area.id, cmd[:phases])

    version =
      Context.ok!(
        WorkflowVersion.propose(%{
          id: Context.next_id(d, "wfv"),
          workflow_id: workflow.id,
          area: area.id,
          number: 1,
          name: cmd[:name],
          description: cmd[:description],
          phases: phases,
          notifies: Support.notifies!(d, area.id, cmd[:notifies], phases),
          by: actor.id,
          at: at
        })
      )

    :ok = Support.forbidden!(d, area, version)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      :ok = free!(d, tx, area.id)
      :ok = d.workflows.save(tx, workflow)
      :ok = d.workflows.save_version(tx, version)

      event =
        Support.emit(ctx, tx, "WorkflowProposed", workflow, %{
          name: version.name,
          version_id: version.id,
          version: version.number
        })

      Context.notify(
        ctx,
        tx,
        area.owner,
        event,
        "New workflow to review in #{area.id}: #{version.name} (#{workflow.id})"
      )

      result = %{
        workflow_id: workflow.id,
        version_id: version.id,
        version: version.number,
        state: workflow.state,
        area: area.id,
        name: version.name
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp free!(d, tx, area) do
    case d.workflows.list(tx, %{areas: [area], states: Workflow.open_states()}) do
      [] ->
        :ok

      [existing | _] ->
        Context.fail!(
          :workflow_exists,
          "Area #{area} already has a workflow (#{existing.id}), #{existing.state}: one per area. " <>
            "Change it with update, or give another way of working its own subarea"
        )
    end
  end
end

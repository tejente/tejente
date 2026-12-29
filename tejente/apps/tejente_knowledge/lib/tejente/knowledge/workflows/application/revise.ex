defmodule Tejente.Knowledge.Workflows.Application.Revise do
  @moduledoc """
  workflow update (WF2): a new version, `pending`; the approved one keeps ruling until the owner
  approves it with `decide`. Only one waits at a time.

  `cmd`: `request_id`, `id` and what changes of `name`, `description`, `phases` (the whole list) and
  `notifies` (the whole list; `[]` tells nobody).
  Returns `{:ok, %{workflow_id, version_id, version, state, area, name}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> revise(d, actor_id, cmd) end)

  defp revise(d, actor_id, cmd) do
    key = Context.idempotency_key("workflow_update", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> revise_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp revise_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {workflow, _} = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, workflow.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :propose)

    if not Enum.any?([:name, :description, :phases, :notifies], &Map.has_key?(cmd, &1)),
      do: Context.fail!(:invalid_input, "update needs name, description, phases or notifies")

    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      {current, versions} = Support.visible!(d, actor, workflow.id, tx)
      version = next_version!(d, actor, current, versions, cmd)
      :ok = Support.forbidden!(d, area, version)
      :ok = d.workflows.save_version(tx, version)

      event =
        Support.emit(ctx, tx, "WorkflowProposed", current, %{
          name: version.name,
          version_id: version.id,
          version: version.number
        })

      Context.notify(
        ctx,
        tx,
        area.owner,
        event,
        "Change of workflow to review in #{area.id}: #{version.name} (#{current.id}), " <>
          "version #{version.number}"
      )

      result = %{
        workflow_id: current.id,
        version_id: version.id,
        version: version.number,
        state: current.state,
        area: area.id,
        name: version.name
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  # What is not sent stays as the version that rules; the whole result is checked again.
  defp next_version!(d, actor, workflow, versions, cmd) do
    if not Workflow.open?(workflow),
      do:
        Context.fail!(
          :invalid_transition,
          "Workflow #{workflow.id} is #{workflow.state}: create another one"
        )

    case WorkflowVersion.pending(versions) do
      nil ->
        :ok

      waiting ->
        Context.fail!(
          :pending_version_exists,
          "Version #{waiting.number} (#{waiting.id}) already waits for the owner: one at a time"
        )
    end

    live = WorkflowVersion.live(versions)

    phases =
      Support.phases!(
        d,
        workflow.area,
        Map.get(cmd, :phases) || Enum.map(live.phases, &Map.from_struct/1)
      )

    notifies =
      case cmd do
        %{notifies: sent} -> Support.notifies!(d, workflow.area, sent, phases)
        _ -> Support.kept_notifies!(d, workflow.area, live, phases)
      end

    Context.ok!(
      WorkflowVersion.propose(%{
        id: Context.next_id(d, "wfv"),
        workflow_id: workflow.id,
        area: workflow.area,
        number: WorkflowVersion.next_number(versions),
        name: Map.get(cmd, :name, live.name),
        description: Map.get(cmd, :description, live.description),
        phases: phases,
        notifies: notifies,
        by: actor.id,
        at: Context.now(d)
      })
    )
  end
end

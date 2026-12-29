defmodule Tejente.Knowledge.Cases.Application.Upgrade do
  @moduledoc """
  workflow case-upgrade (WF55–WF64, ADR-131): an open case moves to the approved version of its workflow,
  keeping its phase, the work under way and its history. `cmd`: `request_id` and `id` of a case, or
  `workflow_id` for every open case of it; `phase`, only with `id`, the equivalent of a current phase the new
  version no longer has; `dry_run: true` answers the same and writes and sends nothing. Only who decides in
  the area upgrades, which is asked again when a repeated call still has cases to move.

  Everything is decided on the case, its version and its open work read again under the lock of the area. A
  work still open that nobody took and that is with who the old version named goes to the responsible of the
  new one, with its handoff after the transaction.

  One case answers `{:ok, %{case_id, status, …}}`, `status` `:upgraded` or `:already_current`, or the error
  that refused it. A workflow answers `{:ok, %{workflow_id, version, cases, left}}`: each case in its own
  transaction, a refused one as `status: :refused` with its `error`, at most 100 of those behind, oldest
  first, and `left` how many are behind beyond them.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.{Case, Flow}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, NoticeQueue}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Notify
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}

  @max_cases 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> upgrade(d, actor_id, cmd, opts) end)

  defp upgrade(d, actor_id, cmd, opts) do
    apply? = cmd[:dry_run] != true
    call = %{actor_id: actor_id, request_id: cmd.request_id, opts: opts, apply?: apply?}

    case {cmd[:id], cmd[:workflow_id]} do
      {id, nil} when is_binary(id) -> one(d, call, id, cmd[:phase])
      {nil, id} when is_binary(id) -> all(d, call, id, cmd[:phase])
      _ -> Context.fail!(:invalid_input, "case-upgrade takes id or workflowId, one of them")
    end
  end

  # ── one case ────────────────────────────────────────────────────────────────

  defp one(d, call, id, phase) do
    key = Context.idempotency_key("case_upgrade", call.request_id)

    result =
      case stored(d, call, key) do
        nil -> upgrade_one(d, call, id, phase, key)
        previous -> previous
      end

    d |> hand_off(call, result) |> preview(call)
  end

  defp upgrade_one(d, call, id, phase, key) do
    actor = Context.resolve!(d, call.actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, id, d.scope)
    :ok = may!(d, actor, seen.area)
    move(d, call, actor, seen.area, seen.id, phase, key)
  end

  # ── every open case of a workflow ───────────────────────────────────────────

  defp all(_d, _call, _id, phase) when not is_nil(phase),
    do: Context.fail!(:invalid_input, "phase goes with the id of one case")

  defp all(d, call, id, nil) do
    key = Context.idempotency_key("case_upgrade_all", call.request_id)

    plan =
      case stored(d, call, key) do
        nil -> plan(d, call, id, key)
        previous -> previous
      end

    actor = Context.resolve!(d, call.actor_id)
    :ok = still_may!(d, call, actor, id, plan)
    cases = Enum.map(plan.ids, &member(d, call, actor, plan.area, &1))

    preview(%{workflow_id: id, version: plan.version, cases: cases, left: plan.left}, call)
  end

  # Which cases the call takes, kept so that repeating it after a failure takes the same ones.
  defp plan(d, call, id, key) do
    actor = Context.resolve!(d, call.actor_id)
    :ok = Context.writable!(d)
    workflow = workflow!(d, actor, id)
    :ok = may!(d, actor, workflow.area)

    d.uow.in_area(d.scope, workflow.area, fn tx ->
      with nil <- stored(d, call, key),
           do: keep(d, tx, call, take(d, tx, workflow), key)
    end)
  end

  defp keep(_d, _tx, %{apply?: false}, plan, _key), do: plan

  defp keep(d, tx, _call, plan, key) do
    :ok = d.idempotency.save(tx, key, plan)
    plan
  end

  defp take(d, tx, workflow) do
    live = live!(d, tx, workflow)

    {behind, current} =
      tx
      |> d.cases.list(%{areas: [workflow.area], states: [:open]})
      |> Enum.filter(&(&1.workflow_id == workflow.id))
      |> Enum.split_with(&(&1.version_id != live.id))

    %{
      workflow_id: workflow.id,
      area: workflow.area,
      version: live.number,
      # those behind first, so that the ones already there never keep them out
      ids: (behind ++ current) |> Enum.take(@max_cases) |> Enum.map(& &1.id),
      left: max(length(behind) - @max_cases, 0)
    }
  end

  # A repeat reads a plan made before: who calls must still see its area and name the same workflow and,
  # while a case of it is left to do, be who may upgrade it now.
  defp still_may!(d, call, actor, id, plan) do
    if not Context.can_see_area?(d, actor, plan.area),
      do: Context.fail!(:not_found, "Workflow #{id} not found")

    if plan.workflow_id != id,
      do: Context.fail!(:invalid_input, "That requestId was used for another workflow")

    if Enum.any?(plan.ids, &(stored(d, call, member_key(call, &1)) == nil)) do
      :ok = Context.writable!(d)
      may!(d, actor, plan.area)
    else
      :ok
    end
  end

  defp member_key(call, id),
    do: Context.idempotency_key("case_upgrade_one", "#{call.request_id}:#{id}")

  # a case of the call, in its own transaction: refusing it stops no other
  defp member(d, call, actor, area, id) do
    key = member_key(call, id)

    moved =
      Context.run(fn ->
        case stored(d, call, key) do
          nil -> move(d, call, actor, area, id, nil, key)
          previous -> previous
        end
      end)

    case moved do
      {:ok, result} ->
        hand_off(d, call, result)

      {:error, error} ->
        %{case_id: id, status: :refused, error: %{code: error.code, message: error.message}}
    end
  end

  # The approved or proposed workflow the actor knows (WF5); the same answer for a hidden and a missing one.
  defp workflow!(d, actor, id) do
    with %Workflow{} = workflow <- d.workflows.get(d.scope, id),
         true <- Context.can_see_area?(d, actor, workflow.area),
         versions = d.workflows.versions(d.scope, workflow.id),
         true <-
           WorkflowVersion.live(versions) != nil or Enum.any?(versions, &(&1.author == actor.id)) or
             Support.owner?(d, actor, workflow.area) do
      workflow
    else
      _ -> Context.fail!(:not_found, "Workflow #{id} not found")
    end
  end

  defp live!(d, reader, workflow) do
    WorkflowVersion.live(d.workflows.versions(reader, workflow.id)) ||
      Context.fail!(:invalid_transition, "Workflow #{workflow.id} has no approved version")
  end

  # ── the change, decided under the lock ──────────────────────────────────────

  defp may!(d, actor, area_id) do
    area = Context.must_area(d, area_id)
    :ok = Context.writable_area!(d, area)

    if Support.owner?(d, actor, area.id),
      do: :ok,
      else: Context.fail!(:forbidden, "Only who decides in area #{area.id} upgrades its cases")
  end

  defp move(d, call, actor, area, id, phase, key) do
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area, fn tx ->
      c = Support.visible!(d, actor, id, tx)

      with nil <- stored(d, call, key),
           do: apply_change(d, ctx, tx, call, change(d, tx, c, phase, actor.id), key)
    end)
  end

  defp apply_change(_d, _ctx, _tx, %{apply?: false}, change, _key), do: answer(change)

  defp apply_change(d, ctx, tx, _call, change, key) do
    result = commit(d, ctx, tx, change)
    :ok = d.idempotency.save(tx, key, result)
    result
  end

  # What moving `c` changes, read with `tx` and writing nothing: the preview and the real run share it.
  defp change(d, tx, c, phase, by) do
    live = WorkflowVersion.live(d.workflows.versions(tx, c.workflow_id))

    case Case.upgrade(c, live, phase, by, Context.now(d)) do
      :already_current ->
        %{already: c}

      {:error, error} ->
        Context.fail!(error.code, "Case #{c.id}: #{error.message}")

      {:ok, upgraded} ->
        old = d.workflows.get_version(tx, c.version_id)
        before = Flow.find(old.phases, Case.current_phase(c))
        now = Flow.find(live.phases, Case.current_phase(upgraded))
        work = open_work(d, tx, c)

        %{
          from: c,
          case: upgraded,
          work: work && renamed(work, upgraded),
          to: work && handed_to(d, work, before, now, c.area),
          by: by
        }
    end
  end

  # the work of the phase the case is on, while it is not closed; a stalled case has none
  defp open_work(_d, _tx, %Case{stalled: %{}}), do: nil

  defp open_work(d, tx, %Case{steps: steps}) do
    with %{work_id: id} <- List.last(steps),
         %Work{} = work <- d.work.get(tx, id),
         true <- Work.open?(work) do
      work
    else
      _ -> nil
    end
  end

  # a renamed phase renames its open work too
  defp renamed(work, %Case{phase: phase, steps: steps}),
    do:
      if(work.phase == phase,
        do: work,
        else: %{work | phase: phase, visit: List.last(steps).visit}
      )

  # Who an untouched work goes to, or nil when it stays: another responsible, checked now.
  defp handed_to(d, work, before, now, area) do
    if target(before.responsible) != target(now.responsible) and
         Work.untouched?(work, before.responsible) do
      case Support.responsible(d, area, now.responsible) do
        {:ok, to} ->
          to

        {:error, why} ->
          Context.fail!(
            :responsible_unavailable,
            "Phase #{now.name} has nobody to do it: #{why}. The case stays as it is"
          )
      end
    end
  end

  defp target(%{role: role}), do: {:role, role}
  defp target(%{system: id}), do: {:system, id}
  defp target(responsible), do: {:person, responsible[:person] || responsible[:agent_of]}

  defp answer(%{already: c}),
    do: %{
      case_id: c.id,
      status: :already_current,
      version: c.version,
      phase: Case.current_phase(c)
    }

  defp answer(%{from: before, case: c, work: work, to: to}) do
    phase = Case.current_phase(c)
    was = Case.current_phase(before)

    Context.compact(%{
      case_id: c.id,
      status: :upgraded,
      from: before.version,
      version: c.version,
      phase: phase,
      phase_from: if(was != phase, do: was),
      work_id: work && work.id,
      handed_to: to && elem(to, 1)
    })
  end

  defp commit(_d, _ctx, _tx, %{already: _} = change), do: answer(change)

  defp commit(d, ctx, tx, %{from: before, case: c, work: work, to: to, by: by} = change) do
    :ok = d.cases.save(tx, c)
    moved = save_work(d, ctx, tx, c, work, to, by)

    upgraded =
      Support.emit(ctx, tx, "CaseUpgraded", c, %{
        from: before.version,
        version: c.version,
        phase: Case.current_phase(c)
      })

    # a system it went to is told now, with the links (ADR-143)
    if to && moved, do: :ok = NoticeQueue.phase(d, tx, upgraded, c, moved)

    case to do
      nil -> answer(change)
      # a system is sent no handoff
      {:system, _} -> answer(change)
      {_kind, who} -> Map.put(answer(change), :notify, who)
    end
  end

  # the work as handed to somebody else, or nil when it stayed
  defp save_work(_d, _ctx, _tx, _c, nil, _to, _by), do: nil

  defp save_work(d, _ctx, tx, _c, work, nil, _by) do
    :ok = d.work.save(tx, work)
    nil
  end

  defp save_work(d, ctx, tx, c, work, to, by) do
    moved = Work.hand_over(work, to, by, Context.now(d))
    :ok = d.work.save(tx, moved)
    about = %{case: c, work: moved}
    removed = Enum.map(work.assignees, & &1.id)
    added = Enum.map(moved.assignees, & &1.id)

    for {type, data} <- [
          {"WorkUnassigned", removed != [] && %{from: removed}},
          {"WorkAssigned", added != [] && %{to: added}}
        ],
        data do
      Context.emit(ctx, tx, type, "work:#{work.id}", work.area, data, about)
    end

    # what the system before had ends with the hand over
    if work.system, do: :ok = d.deliveries.end_codes(tx, {:work, work.id}, Context.now(d))

    moved
  end

  # ── after the transaction ───────────────────────────────────────────────────

  # A request id per case: repeating the call sends what failed and nothing twice.
  defp hand_off(_d, %{apply?: false}, result), do: result
  defp hand_off(_d, _call, %{status: :already_current} = result), do: result

  defp hand_off(d, call, result) do
    {to, result} = Map.pop(result, :notify)

    handoffs =
      if to do
        work = d.work.get(d.scope, result.work_id)
        request_id = "#{call.request_id}:upgrade:#{result.case_id}"
        Notify.run(d, call.actor_id, work, [to], request_id, call.opts)
      else
        []
      end

    Map.put(result, :handoffs, handoffs)
  end

  # a preview neither reads nor uses up the requestId
  defp stored(_d, %{apply?: false}, _key), do: nil
  defp stored(d, _call, key), do: d.idempotency.get(d.scope, key)

  defp preview(result, %{apply?: true}), do: result
  defp preview(result, _call), do: Map.put(result, :dry_run, true)
end

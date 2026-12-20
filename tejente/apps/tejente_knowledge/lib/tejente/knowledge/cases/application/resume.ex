defmodule Tejente.Knowledge.Cases.Application.Resume do
  @moduledoc """
  workflow case-resume (WF33–WF35, ADR-087): a stuck case goes back to work, on a new visit of the phase it is
  stuck on, after checking its responsible again. `cmd`: `request_id` and `id`. Only who decides in the area
  resumes. Returns `{:ok, %{case_id, work_id, phase, version, handoffs}}`, or, when the open work of the case
  was opened by another resume, `%{already_resumed: true, case_id, work_id, phase}`.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Notify

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd, opts) end)

  defp once(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("case_resume", cmd.request_id)

    result =
      case d.idempotency.get(d.scope, key) do
        nil -> resume(d, actor_id, cmd, key)
        previous -> previous
      end

    hand_off(d, actor_id, cmd, opts, result)
  end

  # after the transaction, as case-start does: a retry sends what failed and repeats nothing
  defp hand_off(_d, _actor_id, _cmd, _opts, %{already_resumed: true} = result), do: result

  defp hand_off(d, actor_id, cmd, opts, result) do
    {notify, result} = Map.pop!(result, :notify)
    work = d.work.get(d.scope, result.work_id)
    # a request id of its own: the caller may have used this one to start the case
    handoffs = Notify.run(d, actor_id, work, [notify], "#{cmd.request_id}:resume", opts)
    Map.put(result, :handoffs, handoffs)
  end

  defp resume(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)

    if not Support.owner?(d, actor, area.id),
      do: Context.fail!(:forbidden, "Only who decides in area #{area.id} resumes its cases")

    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      # read again under the lock: another resume, a closing or a cancel may have got there first
      c = Support.visible!(d, actor, seen.id, tx)

      case {d.idempotency.get(d.scope, key), Case.resumed_work(c)} do
        {nil, nil} ->
          reopen(d, ctx, tx, c, key)

        {nil, work_id} ->
          %{already_resumed: true, case_id: c.id, work_id: work_id, phase: c.phase}

        {previous, _} ->
          previous
      end
    end)
  end

  defp reopen(d, ctx, tx, c, key) do
    {name, _since} = stuck!(c)
    phase = Support.phase(d, tx, c, name)

    to =
      case Support.responsible(d, c.area, phase.responsible) do
        {:ok, to} ->
          to

        {:error, why} ->
          Context.fail!(
            :responsible_unavailable,
            "Phase #{name} has nobody to do it: #{why}. The case stays as it is"
          )
      end

    by = ctx.actor.id
    {c, work, notify} = Support.open_phase(d, ctx, tx, c, phase, to, by)
    c = Case.resume(c, name, work.id, by, Context.now(d))
    :ok = d.cases.save(tx, c)
    Support.emit(ctx, tx, "CaseResumed", c, %{phase: name, work_id: work.id})

    result = %{
      case_id: c.id,
      work_id: work.id,
      phase: name,
      version: c.version,
      notify: notify
    }

    :ok = d.idempotency.save(tx, key, result)
    result
  end

  defp stuck!(c) do
    case Case.stuck_phase(c) do
      {:ok, name, since} -> {name, since}
      {:error, error} -> Context.fail!(error.code, error.message)
    end
  end
end

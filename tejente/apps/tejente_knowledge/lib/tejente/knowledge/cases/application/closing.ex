defmodule Tejente.Knowledge.Cases.Application.Closing do
  @moduledoc """
  What closing the work of a phase does to its case (WF13–WF17, ADR-081); the port `CaseClosing` of the work
  domain. `check!/5` refuses before anything is written; `advance/5` runs inside the closing unit of work, so
  the work, the case and the next work change together.
  """
  @behaviour Tejente.Knowledge.Work.Domain.CaseClosing

  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.{Case, Flow}
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Work.Application.Notify
  alias Tejente.Knowledge.Work.Domain.Work

  @max_text 2000

  @impl true
  def asks(_d, %{case_id: nil}), do: nil

  def asks(d, work) do
    c = d.cases.get(d.scope, work.case_id)
    phase = Support.phase(d, d.scope, c, work.phase)

    %{
      id: c.id,
      phase: work.phase,
      branches: Flow.answers(phase),
      requires_approval: phase.requires_approval
    }
  end

  @impl true
  def check!(_d, %{case_id: nil}, _outcome, cmd, _opts) do
    if cmd[:branch],
      do: Context.fail!(:invalid_input, "branch goes with the work of a phase that asks"),
      else: :ok
  end

  def check!(d, work, outcome, cmd, opts) do
    c = d.cases.get(d.scope, work.case_id)
    phases = Support.phases(d, d.scope, c)

    if Flow.find(phases, work.phase).requires_approval and opts[:decide] != true,
      do:
        Context.fail!(
          :approval_required,
          "Phase #{work.phase} needs approval: close it with a key that holds knowledge.claim.decide"
        )

    if Case.current?(c, work.id) do
      _ = Context.ok!(Flow.next(phases, work.phase, outcome, cmd[:branch]))
    end

    :ok
  end

  @impl true
  def record(_d, %{case_id: nil} = work, _outcome, _actor_id, _at), do: {work, %{}}

  def record(d, work, outcome, actor_id, at) do
    c = d.cases.get(d.scope, work.case_id)

    if outcome == :done and Support.phase(d, d.scope, c, work.phase).requires_approval,
      do: {Work.approve(work, actor_id, at), %{approved_by: actor_id, approved_at: at}},
      else: {work, %{}}
  end

  @impl true
  def advance(_d, _ctx, _tx, %{case_id: nil}, _cmd), do: nil

  def advance(d, ctx, tx, work, cmd) do
    c = d.cases.get(tx, work.case_id)

    if Case.current?(c, work.id), do: move(d, ctx, tx, c, work, cmd), else: standing(c, nil, nil)
  end

  defp move(d, ctx, tx, c, work, cmd) do
    now = Context.now(d)
    by = ctx.actor.id
    phases = Support.phases(d, tx, c)
    step = Context.ok!(Flow.next(phases, work.phase, cmd.outcome, cmd[:branch]))

    facts = %{
      outcome: cmd.outcome,
      branch: cmd[:branch],
      by: by,
      approved: Map.has_key?(work.result, :approved_by)
    }

    c = Case.close_step(c, work.id, facts, now)
    {c, next, notify} = follow(d, ctx, tx, c, step, by)
    :ok = d.cases.save(tx, c)
    standing(c, next, notify)
  end

  defp follow(_d, _ctx, _tx, c, :stay, _by), do: {c, nil, nil}

  defp follow(d, ctx, tx, c, :end, by) do
    c = Case.finish(c, by, Context.now(d))
    Support.emit(ctx, tx, "CaseFinished", c, %{phase: c.phase})
    {c, nil, nil}
  end

  defp follow(d, ctx, tx, c, {:phase, phase}, by) do
    case Support.responsible(d, c.area, phase.responsible) do
      {:ok, to} ->
        {c, work, notify} = Support.open_phase(d, ctx, tx, c, phase, to, by)
        Support.emit(ctx, tx, "CaseAdvanced", c, %{phase: c.phase, work_id: work.id})
        {c, work, notify}

      {:error, why} ->
        c = Case.stall(c, phase.name, why, by, Context.now(d))
        event = Support.emit(ctx, tx, "CaseStalled", c, %{phase: phase.name})
        owner = Context.must_area(d, c.area).owner

        Context.notify(
          ctx,
          tx,
          owner,
          event,
          "Caso parado (#{c.id}): la fase siguiente no tiene responsable"
        )

        {c, nil, nil}
    end
  end

  defp standing(c, next, notify),
    do:
      Context.compact(%{
        case_id: c.id,
        state: c.state,
        phase: c.phase,
        next_work_id: next && next.id,
        notify: notify,
        stalled: c.stalled
      })

  # The owner of the area is told with a handoff about the work whose closing could not go on (WF17).
  @impl true
  def after_close(
        d,
        actor_id,
        %{case: %{stalled: stalled} = advance, work_id: id},
        request_id,
        opts
      ) do
    work = d.work.get(d.scope, id)
    c = d.cases.get(d.scope, advance.case_id)
    owner = Context.must_area(d, c.area).owner

    text =
      "El caso «#{c.name}» (#{c.id}) no ha avanzado a la fase «#{stalled.phase}»: #{stalled.reason}. " <>
        "No se ha creado ningún trabajo."

    cmd = %{
      request_id: "#{request_id}:stalled",
      to: owner,
      work_id: id,
      text: String.slice(text, 0, @max_text)
    }

    # a handoff that cannot be sent does not undo the closing: the case says it is stalled
    _ = Send.run(d, actor_id, cmd, Map.put(opts, :members, Notify.holders(d, owner, work)))
    :ok
  end

  def after_close(_d, _actor_id, _result, _request_id, _opts), do: :ok
end

defmodule Tejente.Knowledge.Cases.Application.SweepLate do
  @moduledoc """
  case_overdue (WF27, ADR-082): the one background process for every case. A phase work past the expected time of
  its take is marked late once: `WorkOverdue` is emitted, its assignees and the owner of the area are noticed and
  the case notes it. With `onOverdue: reopen`, a work `in_progress` goes back to `open` for its role. A blocked
  work is only told. Safe to re-run: each work is read again in its own transaction.

  Returns `{:ok, %{late: [work_id], reopened: [work_id]}}`.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}), do: Context.run(fn -> sweep(d) end)

  defp sweep(d) do
    now = Context.now(d)

    {d, late} = Deps.deciding(d, &late_works(&1, now))
    told = Enum.flat_map(late, &tell(d, &1, now))

    %{
      late: Enum.map(told, &elem(&1, 0)),
      reopened: for({id, true} <- told, do: id)
    }
  end

  defp late_works(d, now) do
    d.work.list(d.scope, %{states: [:in_progress, :blocked]})
    |> Enum.filter(&(&1.case_id && Work.to_tell_late?(&1, now)))
  end

  defp tell(d, candidate, now) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, candidate.area, fn tx ->
      work = d.work.get(tx, candidate.id)
      c = work && d.cases.get(tx, work.case_id)

      if c && Work.to_tell_late?(work, now) && Case.current?(c, work.id),
        do: [late(d, ctx, tx, c, work, now)],
        else: []
    end)
  end

  defp late(d, ctx, tx, c, work, now) do
    by = ctx.actor.id
    phase = Support.phase(d, tx, c, work.phase)
    told = Work.told_late(work)
    due = work.expected_at

    {saved, reopened?} =
      if phase.on_overdue == "reopen" and work.state == :in_progress do
        reopened = Context.ok!(Work.move(told, :open, by, now, "Expected time passed"))

        data = %{to: :open, reason: "Expected time passed"}

        # not saved yet: what is mailed says who has it once reopened
        Context.emit(ctx, tx, "WorkStateChanged", "work:#{work.id}", work.area, data, %{
          work: reopened
        })

        {reopened, true}
      else
        {told, false}
      end

    :ok = d.work.save(tx, saved)
    :ok = d.cases.save(tx, Case.late(c, by, now))

    event =
      Context.emit(ctx, tx, "WorkOverdue", "work:#{work.id}", work.area, %{
        title: work.title,
        due_at: due
      })

    owner = Context.must_area(d, work.area).owner

    for to <- Enum.uniq(Enum.map(work.assignees, & &1.id) ++ [owner]),
        do: Context.notify(ctx, tx, to, event, "Fase con retraso: #{work.title} (#{work.id})")

    {work.id, reopened?}
  end
end

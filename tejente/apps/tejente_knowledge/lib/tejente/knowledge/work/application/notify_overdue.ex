defmodule Tejente.Knowledge.Work.Application.NotifyOverdue do
  @moduledoc """
  work_overdue (request 17, WK11): background process. An open work past its due date tells its assignees and
  the owner of its area, once: `WorkOverdue` is emitted and noticed, and the work remembers it. A new due date
  makes it able to be late again. Safe to re-run: each work is re-checked in its own transaction.

  Returns `{:ok, %{notified: [work_id]}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}), do: Context.run(fn -> sweep(d) end)

  defp sweep(d) do
    now = Context.now(d)

    {d, due} = Deps.deciding(d, &overdue(&1, now))
    %{notified: Enum.flat_map(due, &notify(d, &1, now))}
  end

  defp overdue(d, now) do
    d.work.list(d.scope, %{states: Work.standing()})
    |> Enum.filter(&Work.overdue?(&1, now))
  end

  defp notify(d, candidate, now) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, candidate.area, fn tx ->
      work = d.work.get(tx, candidate.id)
      if work && Work.overdue?(work, now), do: tell(d, ctx, tx, work, now), else: []
    end)
  end

  defp tell(d, ctx, tx, work, now) do
    :ok = d.work.save(tx, Work.notified_overdue(work, now))

    event =
      Context.emit(ctx, tx, "WorkOverdue", "work:#{work.id}", work.area, %{
        title: work.title,
        due_at: work.due_at
      })

    owner = Context.must_area(d, work.area).owner
    recipients = Enum.uniq(Enum.map(work.assignees, & &1.id) ++ [owner])

    for to <- recipients,
        do: Context.notify(ctx, tx, to, event, "Trabajo vencido: #{work.title} (#{work.id})")

    [work.id]
  end
end

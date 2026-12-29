defmodule Tejente.Knowledge.ExternalSystems.Application.PhaseStart do
  @moduledoc """
  The notice of a phase was delivered: its work goes to `in_progress`, by the system, and its expected time
  starts to count (ADR-143). One that waits for other works, that somebody else has or that already moved is
  left as it is.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.PhaseWork
  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Work.Application.Waiting
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), Tx.t(), Delivery.t(), DateTime.t()) :: :ok
  def run(%Deps{} = d, tx, %Delivery{} = delivery, at) do
    with true <- Delivery.phase?(delivery),
         %Work{state: :open} = work <- d.work.get(tx, delivery.work_id),
         c = d.cases.get(tx, delivery.case_id),
         true <- PhaseWork.held?(delivery, work, c),
         false <- Waiting.waiting?(d, work, tx),
         {:ok, moved} <- Work.move(work, :in_progress, delivery.system_id, at, nil) do
      :ok = d.work.save(tx, moved)
      ctx = Context.new(d, %{id: delivery.system_id, kind: :system, roles: []})

      Context.emit(
        ctx,
        tx,
        "WorkStateChanged",
        "work:#{work.id}",
        work.area,
        %{to: :in_progress, reason: nil},
        %{case: c, work: moved}
      )

      :ok
    else
      _ -> :ok
    end
  end
end

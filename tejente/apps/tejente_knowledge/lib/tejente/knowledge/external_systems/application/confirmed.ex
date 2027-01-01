defmodule Tejente.Knowledge.ExternalSystems.Application.Confirmed do
  @moduledoc """
  An imported system was confirmed here (ADR-158): the notices of the phases open for it are queued, each with
  the code of a new notice. Nothing that happened before is queued. Asked again it queues nothing twice.
  """
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.ExternalSystems.Domain.{Delivery, ExternalSystem}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.Work

  @spec tell_open(Deps.t(), String.t()) :: :ok
  def tell_open(%Deps{} = d, system_id) do
    for %Work{system: ^system_id, assignees: []} = work <-
          d.work.list(d.scope, %{states: [:open, :in_progress, :blocked]}),
        is_binary(work.case_id) do
      d.uow.in_area(d.scope, work.area, fn tx -> tell(d, tx, work) end)
    end

    :ok
  end

  defp tell(d, tx, work) do
    c = d.cases.get(tx, work.case_id)
    system = d.external_systems.get(tx, work.system)

    if c && c.state == :open && Case.current?(c, work.id) && system &&
         ExternalSystem.allows?(system, c.area),
       do: queue(d, tx, c, work)
  end

  defp queue(d, tx, c, work) do
    d.deliveries.enqueue(
      tx,
      Delivery.new(%{
        id: d.ids.next(d.scope, "msg"),
        system_id: work.system,
        case_id: c.id,
        area: c.area,
        event_id: "confirmed:#{work.id}:#{work.visit}",
        event: "work.assigned",
        stream: "work:" <> work.id,
        number: d.deliveries.next_number(tx, c.id),
        work_id: work.id,
        visit: work.visit,
        at: Context.now(d)
      })
    )
  end
end

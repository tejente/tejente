defmodule Tejente.Knowledge.Shared.Application.NoticeQueue do
  @moduledoc """
  Puts in the queue of each external system what an event of a case tells it (XN4, ADR-142). Runs inside
  `Context.emit/7`, in the transaction of the event, and keeps ids: the case is composed when it is sent.

  An event of a case, or of a work of one, costs one read of what the version of the case tells and, on
  Postgres, the savepoint around it; any other event costs nothing. Which events and phases are told is that
  of the version the case follows.
  """
  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery
  alias Tejente.Knowledge.Follows.Domain.Events
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Work.Domain.Work

  @doc """
  The notice of a phase an external system does, whatever `notifies` says (ADR-143), in the transaction of
  the event and failing with it. The one `notifies` queued for this same event, if any, is the one that
  carries the links: the system gets the phase once. Any code of an earlier notice of the work ends.
  """
  @spec phase(Deps.t(), Tx.t(), map(), map(), Work.t()) :: :ok
  def phase(%Deps{} = d, tx, event, c, %Work{system: system} = work) when is_binary(system) do
    :ok = d.deliveries.end_codes(tx, {:work, work.id}, event.at)

    if not d.deliveries.attach(tx, system, event.id, work.id, work.visit) do
      d.deliveries.enqueue(
        tx,
        Delivery.new(%{
          id: d.ids.next(d.scope, "msg"),
          system_id: system,
          case_id: c.id,
          area: c.area,
          event_id: event.id,
          event: phase_event(event.type),
          stream: event.stream,
          number: d.deliveries.next_number(tx, c.id),
          work_id: work.id,
          visit: work.visit,
          at: event.at
        })
      )
    end

    :ok
  end

  def phase(_d, _tx, _event, _case, _work), do: :ok

  # a case that changed version handed its work to the system: that work is assigned to it
  defp phase_event("WorkCreated"), do: "work.created"
  defp phase_event("CaseUpgraded"), do: "work.assigned"

  @spec enqueue(Deps.t(), Tx.t(), map(), map()) :: :ok
  def enqueue(%Deps{} = d, tx, event, about) do
    with %{phases?: true} = spec <- Events.by_type(event.type),
         source when source != nil <- source(event, about) do
      ref = "#{event.type} #{event.id} in #{d.scope.network_id}"
      d.deliveries.isolated(tx, ref, fn -> queue(d, tx, spec.name, event, source, about) end)
    else
      _ -> :ok
    end
  end

  # the case of the caller may not be stored yet: what it holds is used
  defp source(%{stream: "case:" <> id}, about), do: version_of(about) || {:case, id}

  defp source(%{stream: "work:" <> id}, %{work: work} = about) do
    if work.case_id, do: version_of(about) || {:work, id}
  end

  defp source(%{stream: "work:" <> id}, _about), do: {:work, id}
  defp source(_event, _about), do: nil

  defp version_of(%{case: c}), do: {:version, c.version_id, c.id, c.area}
  defp version_of(_about), do: nil

  defp queue(d, tx, name, event, source, about) do
    with %{notifies: [_ | _]} = told <- d.deliveries.notifying(tx, source),
         [_ | _] = systems <- wanting(told.notifies, name, phase(event, told, about)) do
      number = d.deliveries.next_number(tx, told.case_id)

      Enum.each(systems, fn system ->
        d.deliveries.enqueue(
          tx,
          Delivery.new(%{
            id: d.ids.next(d.scope, "msg"),
            system_id: system,
            case_id: told.case_id,
            area: told.area,
            event_id: event.id,
            event: name,
            stream: event.stream,
            number: number,
            at: event.at
          })
        )
      end)
    end

    :ok
  end

  # that of the work for an event of a work, else what the event of the case says
  defp phase(%{stream: "work:" <> _}, told, about),
    do: (about[:work] && about[:work].phase) || told[:phase]

  defp phase(event, _told, _about), do: event.data[:phase]

  defp wanting(notifies, name, phase) do
    for %{system: system, events: events} <- notifies,
        Enum.any?(events, &wanted?(&1, name, phase)),
        do: system
  end

  defp wanted?(%{event: name, phases: nil}, name, _phase), do: true

  defp wanted?(%{event: name, phases: phases}, name, phase),
    do: Enum.any?(phases, &Work.same_phase?(phase, &1))

  defp wanted?(_entry, _name, _phase), do: false
end

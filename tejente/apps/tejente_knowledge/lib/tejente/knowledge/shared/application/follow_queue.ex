defmodule Tejente.Knowledge.Shared.Application.FollowQueue do
  @moduledoc """
  Puts in the queue of the workflow subscriptions what an event tells them (WF41, ADR-125). Runs inside
  `Context.emit/7`, in the transaction of the event, with the values of that moment. It reads the
  subscriptions of the area of the event and, with none, nothing else; on Postgres that read sits in a
  savepoint, so it costs three statements. Whether the person may still see it is looked at when sending.

  `about` carries the case and the work of the caller: at that point they may not be stored yet.
  """
  alias Tejente.Knowledge.Follows.Domain.{Events, Follow}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.Tx

  @spec enqueue(Deps.t(), Tx.t(), map(), map()) :: :ok
  def enqueue(%Deps{} = d, tx, event, about) do
    case Events.by_type(event.type) do
      nil -> :ok
      spec -> d.follows.isolated(tx, ref(d, event), fn -> queue(d, tx, spec, event, about) end)
    end
  end

  # what names a lost mail in the log: ids only
  defp ref(d, event), do: "#{event.type} #{event.id} in #{d.scope.network_id}"

  defp queue(d, tx, spec, event, about) do
    with [_ | _] = follows <- d.follows.for_area(tx, event.area),
         {workflow_id, phase, facts} <- source(d, tx, event, about),
         [_ | _] = wanting <-
           Enum.filter(follows, fn f ->
             f.workflow_id == workflow_id and Follow.wants?(f, spec.name, phase) and
               not Context.awaiting?(d, f.recipient)
           end) do
      data =
        facts.()
        |> Map.merge(%{
          name: spec.name,
          workflow_id: workflow_id,
          area: event.area,
          phase: phase,
          actor: event.actor,
          at: event.at
        })
        |> Map.reject(fn {_, v} -> is_nil(v) end)

      Enum.each(wanting, fn follow ->
        d.follows.enqueue(tx, %{
          follow_id: follow.id,
          recipient: follow.recipient,
          event_id: event.id,
          queued_at: event.at,
          data: data
        })
      end)
    end

    :ok
  end

  # {workflow id, phase, fn -> the other values}: the values are read only when somebody wants them
  defp source(d, tx, %{stream: "workflow:" <> id} = e, _about) do
    facts = fn ->
      %{
        workflow: e.data[:name] || workflow_name(d, tx, id),
        version_id: e.data[:version_id],
        reason: e.data[:reason]
      }
    end

    {id, nil, facts}
  end

  defp source(d, tx, %{stream: "case:" <> id} = e, about) do
    case about[:case] || d.cases.get(tx, id) do
      nil -> nil
      c -> {c.workflow_id, e.data[:phase], fn -> case_facts(d, tx, c, e) end}
    end
  end

  defp source(d, tx, %{stream: "work:" <> id} = e, about) do
    with %{case_id: case_id} = work when is_binary(case_id) <-
           about[:work] || d.work.get(tx, id),
         c when c != nil <- about[:case] || d.cases.get(tx, case_id) do
      {c.workflow_id, work.phase, fn -> work_facts(d, tx, c, work, e) end}
    else
      _ -> nil
    end
  end

  defp source(_d, _tx, _event, _about), do: nil

  defp case_facts(d, tx, c, e) do
    Map.merge(holders(d, tx, current_work(d, tx, c, e.type)), %{
      workflow: version_name(d, tx, c),
      case_id: c.id,
      case: c.name,
      previous_phase: previous(c, e.type),
      reason: case_reason(c, e),
      to: e.data[:route] == :exit && e.data[:to]
    })
    |> Map.reject(fn {_, v} -> v == false end)
  end

  defp work_facts(d, tx, c, work, e) do
    Map.merge(holders(d, tx, work), %{
      workflow: version_name(d, tx, c),
      case_id: c.id,
      case: c.name,
      work_id: work.id,
      title: work.title,
      # the event says where it went: the work may not be saved yet
      state: e.data[:to] |> state_of(e) || work.state,
      outcome: e.data[:outcome],
      reason: e.data[:reason]
    })
  end

  # `to` is the new state of `WorkStateChanged`, and the new assignees of `WorkAssigned`
  defp state_of(to, %{type: "WorkStateChanged"}), do: to
  defp state_of(_to, _event), do: nil

  # who has the work of the phase the case is on; nobody once it ended or has no work
  defp current_work(d, tx, c, type)
       when type in ["CaseStarted", "CaseAdvanced", "CaseResumed", "CaseBlocked"] do
    case List.last(c.steps) do
      %{work_id: id} -> d.work.get(tx, id)
      nil -> nil
    end
  end

  defp current_work(_d, _tx, _c, _type), do: nil

  defp holders(_d, _tx, nil), do: %{assignees: []}

  # the external system that has it, by name, as the pages of the work say (XP2)
  defp holders(d, tx, %{system: id, assignees: []}) when is_binary(id) do
    system = d.external_systems.get(tx, id)
    %{assignees: [], system: (system && system.name) || id}
  end

  defp holders(_d, _tx, work),
    do: %{assignees: Enum.map(work.assignees, & &1.id), role: work.role}

  # the phase it comes from: the one before the step just opened, or the one that could not go on
  defp previous(c, "CaseAdvanced") do
    case Enum.take(c.steps, -2) do
      [%{phase: phase}, _] -> phase
      _ -> nil
    end
  end

  defp previous(c, "CaseStalled"), do: c.phase
  defp previous(_c, _type), do: nil

  defp case_reason(c, %{type: "CaseStalled"}), do: c.stalled && c.stalled.reason
  defp case_reason(c, %{type: "CaseCancelled"}), do: c.reason
  defp case_reason(_c, e), do: e.data[:reason]

  defp version_name(d, tx, c), do: d.workflows.get_version(tx, c.version_id).name

  # an archive names no version: the last approved one, or the last one there was
  defp workflow_name(d, tx, id) do
    versions = d.workflows.versions(tx, id)
    approved = versions |> Enum.filter(&(&1.state == :approved)) |> List.last()

    case approved || List.last(versions) do
      %{name: name} -> name
      nil -> nil
    end
  end
end

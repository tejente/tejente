defmodule Tejente.Knowledge.Pending.Application.Sources.Work do
  @moduledoc """
  The standing works assigned to the actor in the areas it sees that this key can take: not held by another key
  and not given to another agent (WK21). The handoff that assigning sent, while this
  key has not acknowledged it, is the same matter (PN6): the work covers it, blocks and is closed by
  acknowledging it, which starts the work. A role work (WF15) also waits for every holder who may take it. A work that waits for another is left
  out (WK34).
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Application.Sources.Handoff
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Work.Application.{Notify, Waiting}
  alias Tejente.Knowledge.Work.Domain.Work

  @impl true
  def type, do: :work

  @impl true
  def permission, do: "knowledge.work.read"

  @impl true
  def events,
    do:
      ~w(WorkCreated WorkAssigned WorkUnassigned WorkStateChanged WorkClosed WorkClaimed WorkOverdue
         WorkDependenciesChanged WorkUnblocked CaseUpgraded) ++
        Handoff.events()

  @impl true
  def items(d, q, only) do
    works =
      Enum.filter(
        works(d, q, only),
        &(mine?(&1, q) or takeable?(&1, q))
      )

    # one that waits is not work to do (WK34); its assignment stays as a handoff
    waiting = Waiting.waiting_ids(d, works)
    works = Enum.reject(works, &MapSet.member?(waiting, &1.id))

    handoffs = assignment_handoffs(d, q, only)
    Enum.map(works, &item(&1, q, Map.get(handoffs, &1.id, [])))
  end

  # A lease lapses by the clock, when the work comes back to the other keys; and a phase work gets late.
  @impl true
  def next_change(d, q) do
    for work <- works(d, q, :all),
        Work.assignee?(work, q.actor.id) or work.role in q.actor.roles,
        at <- changes_at(work, q) do
      at
    end
    |> Enum.min(DateTime, fn -> nil end)
  end

  defp changes_at(work, q) do
    claim = Work.live_claim(work, q.now, q.actor.id, q.available)
    due = work.expected_at
    ahead = due && DateTime.compare(due, q.now) == :gt
    Enum.reject([claim && claim.expires_at, if(ahead, do: due)], &is_nil/1)
  end

  defp mine?(work, q),
    do:
      Work.assignee?(work, q.actor.id) and
        Work.may_take?(work, q.actor.id, q.key, q.now, q.available)

  defp takeable?(work, q),
    do: Work.role_takeable?(work, q.actor.id, q.actor.roles, q.key, q.now, q.available)

  defp works(d, q, :all),
    do: d.work.list(d.scope, %{areas: q.areas, states: Work.standing()})

  defp works(d, q, items) do
    for work <- d.work.get_many(d.scope, Enum.map(items, & &1.id)),
        work.area in q.areas and work.state in Work.standing(),
        do: work
  end

  # A key that may not read handoffs is not told of them. For items of a tray, only the handoffs they
  # cover are read again.
  defp assignment_handoffs(d, q, only) do
    if Query.may?(q, Handoff.permission()),
      do: by_work(Handoff.waiting(d, q, Handoff.covered(d, q, only))),
      else: %{}
  end

  defp by_work(waiting) do
    anchored = for {%{anchor: %{type: :work, id: id}} = h, _area} <- waiting, do: {id, h}
    Enum.group_by(anchored, &elem(&1, 0), &elem(&1, 1))
  end

  # Only the handoff that assigning sent: what the same sender writes afterwards is another matter.
  defp item(work, q, handoffs) do
    assignment = Enum.find(work.assignees, &(&1.id == q.actor.id))
    mine = Enum.filter(handoffs, &assigned_by?(&1, work, q.actor.id, assignment))

    # late is more urgent than the rest, but not than what blocks others (WF28)
    late? = mine == [] and Work.late?(work, q.now)

    %Item{
      type: :work,
      id: work.id,
      area: work.area,
      since: if(assignment, do: assignment.at, else: work.created_at),
      urgency: urgency(mine, late?),
      expires_at: if(late?, do: work.expected_at || work.late_at),
      covers: Enum.map(mine, &{:handoff, &1.id}),
      raw: {work, List.first(mine)}
    }
  end

  defp urgency([], true), do: :expires
  defp urgency([], false), do: :normal
  defp urgency(_handoffs, _late), do: :blocks

  defp assigned_by?(handoff, work, _to, nil), do: Work.role_assignment?(handoff, work)

  defp assigned_by?(handoff, work, to, assignment),
    do: Notify.assignment?(handoff, work.id, to, assignment)

  @impl true
  def present(_d, q, items) do
    for %{raw: {work, handoff}} = item <- items do
      {label, line} =
        if Work.late?(work, q.now),
          do: {:late_work, "Overdue: #{work.title}"},
          else: {:work, work.title}

      %{
        item
        | summary: PendingSource.line(line),
          view: %{label: label, text: work.title, open: {:work, work.id}},
          closes_with: closes(work, handoff, Work.assignee?(work, q.actor.id))
      }
    end
  end

  defp closes(_work, %{id: handoff}, _assigned?),
    do: PendingSource.closes("handoff", "ack", %{"handoffId" => handoff}, ["requestId"])

  # a role work to take, also one whose taker let the lease lapse
  defp closes(%{state: state, id: id}, nil, assigned?) when state == :open or not assigned?,
    do:
      PendingSource.closes("work", "update", %{"id" => id, "state" => "in_progress"}, [
        "requestId"
      ])

  defp closes(%{id: id}, nil, _assigned?),
    do: PendingSource.closes("work", "close", %{"id" => id}, ["requestId", "outcome", "reason"])
end

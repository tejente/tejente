defmodule Tejente.Knowledge.Cases.Application.Support do
  @moduledoc false
  # What the use cases of cases share (ADR-081): who sees one, the work of a phase and who gets it, what
  # hangs from it and the shape shown.
  alias Tejente.Knowledge.Cases.Domain.{Case, Flow}
  alias Tejente.Knowledge.Documents.Application.Source
  alias Tejente.Knowledge.Pointers.Application.Support, as: Pointers
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.Work

  @max_title 200
  @max_description 4000

  @doc "The case, if the actor sees its area; `not_found` for a missing one and a hidden one alike (WF22)."
  def visible!(%Deps{} = d, actor, id, reader) do
    with %Case{} = c <- id && d.cases.get(reader, id),
         true <- Context.can_see_area?(d, actor, c.area) do
      c
    else
      _ -> Context.fail!(:not_found, "Case #{id} not found")
    end
  end

  def owner?(%Deps{} = d, actor, area), do: d.access.can_decide?(d.scope, actor, area, "approve")

  @doc "The visible areas, narrowed to `wanted`; an area the actor cannot see is refused."
  def areas!(%Deps{} = d, actor, wanted) do
    visible = for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    for a <- List.wrap(wanted),
        a not in visible,
        do: Context.fail!(:area_not_found, "Area #{a} not found")

    if List.wrap(wanted) == [],
      do: visible,
      else: Enum.filter(visible, &(&1 in List.wrap(wanted)))
  end

  @doc "The phases the case follows: those of the version it was born with."
  def phases(%Deps{} = d, reader, %Case{version_id: id}),
    do: d.workflows.get_version(reader, id).phases

  def phase(%Deps{} = d, reader, %Case{} = c, name), do: Flow.find(phases(d, reader, c), name)

  @doc """
  Who the work of a phase is for, checked now: a template approved long ago may name somebody who left or who
  does not see the area. `{:ok, {:assignee, id} | {:role, role}}` or `{:error, why}`.
  """
  def responsible(%Deps{} = d, area, %{role: role}) do
    holds? = fn actor -> role in actor.roles and Context.can_see_area?(d, actor, area) end

    if Enum.any?(d.access.actors(d.scope), holds?),
      do: {:ok, {:role, role}},
      else: {:error, "nobody holding #{role} sees area #{area}"}
  end

  def responsible(%Deps{} = d, area, responsible) do
    id = responsible[:person] || responsible[:agent_of]

    case Context.resolve(d, id) do
      %{kind: :person} = actor ->
        if Context.can_see_area?(d, actor, area),
          do: {:ok, {:assignee, id}},
          else: {:error, "#{id} cannot see area #{area}"}

      _ ->
        {:error, "#{id} is not a person of this network"}
    end
  end

  @doc """
  Creates the work of `phase` for the case, inside the unit of work, and moves the case to it. `by` is who
  made it happen: who assigns, and who sends the handoff. Returns `{case, work, notify}`.
  """
  def open_phase(%Deps{} = d, ctx, tx, %Case{} = c, phase, to, by) do
    now = Context.now(d)

    {assignees, role, notify} =
      case to do
        {:assignee, id} -> {[id], nil, id}
        {:role, role} -> {[], role, role}
      end

    work =
      Work.create(%{
        id: Context.next_id(d, "work"),
        area: c.area,
        title: fill(phase.work_title, c.name, @max_title),
        description: fill(phase.work_description, c.name, @max_description),
        acceptance: phase.closes,
        author: c.author,
        by: by,
        assignees: assignees,
        case_id: c.id,
        phase: phase.name,
        visit: Case.next_visit(c, phase.name),
        role: role,
        at: now
      })

    :ok = d.work.save(tx, work)

    Context.emit(ctx, tx, "WorkCreated", "work:#{work.id}", c.area, %{
      title: work.title,
      priority: work.priority
    })

    if assignees != [],
      do: Context.emit(ctx, tx, "WorkAssigned", "work:#{work.id}", c.area, %{to: assignees})

    {Case.open_step(c, phase.name, work.id, by, now), work, notify}
  end

  defp fill(nil, _name, _max), do: nil
  defp fill(text, name, max), do: text |> String.replace("{case}", name) |> String.slice(0, max)

  def emit(ctx, tx, type, %Case{} = c, data),
    do: Context.emit(ctx, tx, type, "case:#{c.id}", c.area, data)

  # ── what hangs from a case ──────────────────────────────────────────────────

  @doc "Whether the actor sees the claim, custody document or pointer."
  def sees?(%Deps{} = d, actor, :claim, id) do
    case d.claims.get(d.scope, id) do
      nil -> false
      claim -> Context.can_see?(d, actor, claim)
    end
  end

  def sees?(%Deps{} = d, actor, :document, id), do: Source.readable?(d, actor, id)

  def sees?(%Deps{} = d, actor, :pointer, id) do
    case d.pointers.get(d.scope, id) do
      nil -> false
      pointer -> Pointers.visible?(d, actor, pointer, d.scope)
    end
  end

  def sees?(_d, _actor, _type, _id), do: false

  # ── how a case is shown ─────────────────────────────────────────────────────

  @doc "A case in a list: where it stands."
  def summary(%Case{} = c) do
    c
    |> Map.take([:id, :area, :workflow_id, :version, :name, :state, :phase, :stalled])
    |> Map.merge(%{author: c.author, created_at: c.created_at, ended_at: c.ended_at})
    |> Context.compact()
  end

  @doc """
  A case with every phase it reached: the work, who has it, who closed and approved it and how long it took
  (WF21). What hangs from it and the claims its works left, only those the actor sees.
  """
  def view(%Deps{} = d, actor, %Case{} = c) do
    works = Map.new(d.work.get_many(d.scope, Enum.map(c.steps, & &1.work_id)), &{&1.id, &1})
    now = Context.now(d)

    Map.merge(summary(c), %{
      reason: c.reason,
      steps: Enum.map(c.steps, &step_view(d, actor, &1, works[&1.work_id], now, c)),
      attachments: Enum.filter(c.attachments, &sees?(d, actor, &1.type, &1.id)),
      history: Enum.filter(c.history, &history_seen?(d, actor, &1))
    })
    |> Context.compact()
  end

  defp history_seen?(d, actor, %{kind: :attached, detail: %{type: type, id: id}}),
    do: sees?(d, actor, type, id)

  defp history_seen?(_d, _actor, _entry), do: true

  defp step_view(d, actor, step, work, now, c) do
    # a step still open counts up to now, or to when the case ended
    until = step.closed_at || c.ended_at || now

    step
    |> Map.merge(work_facts(d, actor, work))
    |> Map.put(:duration_seconds, DateTime.diff(until, step.opened_at))
    |> Context.compact()
  end

  # what the step reads from its work: where it is, who has it and the claim it left
  defp work_facts(_d, _actor, nil), do: %{}

  defp work_facts(d, actor, work),
    do: %{
      state: work.state,
      assignees: Enum.map(work.assignees, & &1.id),
      role: work.role,
      claim_id: seen_claim(d, actor, work.result)
    }

  defp seen_claim(d, actor, %{claim_id: id}), do: if(sees?(d, actor, :claim, id), do: id)
  defp seen_claim(_d, _actor, _result), do: nil
end

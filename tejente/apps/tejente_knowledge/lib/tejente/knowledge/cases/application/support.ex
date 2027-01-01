defmodule Tejente.Knowledge.Cases.Application.Support do
  @moduledoc false
  # What the use cases of cases share (ADR-081): who sees one, the work of a phase and who gets it, what
  # hangs from it and the shape shown.
  alias Tejente.Knowledge.Cases.Application.Hanging
  alias Tejente.Knowledge.Cases.Domain.{Case, Flow}
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, NoticeQueue}
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Application.Support, as: WorkflowSupport

  @max_title 200
  @max_description 4000

  @doc "The case, if the actor sees its area; `not_found` for a missing one and a hidden one alike (WF22)."
  def visible!(%Deps{} = d, actor, id, reader) do
    # no id holds a NUL, and Postgres raises when asked for one
    with %Case{} = c <- id && not String.contains?(id, <<0>>) && d.cases.get(reader, id),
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
  does not see the area. `{:ok, {:assignee, id} | {:role, role} | {:system, id}}` or `{:error, why}`.
  """
  def responsible(%Deps{} = d, area, %{system: id}) do
    system = d.external_systems.get(d.scope, id)

    # one that waits to be confirmed after an import is given the phase, and told when it is (ADR-158)
    if system && (ExternalSystem.allows?(system, area) or ExternalSystem.awaits?(system, area)),
      do: {:ok, {:system, id}},
      else: {:error, "external system #{id} is not available in area #{area}"}
  end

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

  @doc "Who a blocked phase hands to: who the template names while they see the area, else its owner (WF30)."
  def escalation(%Deps{} = d, area, handoff) do
    case responsible(d, area, handoff) do
      {:ok, {_kind, to}} -> to
      {:error, _} -> Context.must_area(d, area).owner
    end
  end

  @doc """
  Creates the work of `phase` for the case, inside the unit of work, and moves the case to it. `by` is who
  made it happen: who assigns, and who sends the handoff. Returns `{case, work, notify}`.
  """
  def open_phase(%Deps{} = d, ctx, tx, %Case{} = c, phase, to, by) do
    now = Context.now(d)

    # a system is sent no handoff: it gets the notice of the phase (ADR-143)
    {assignees, role, system, notify} =
      case to do
        {:assignee, id} -> {[id], nil, nil, id}
        {:role, role} -> {[], role, nil, role}
        {:system, id} -> {[], nil, id, nil}
        # the phase a form submission completes is done by nobody (FM43)
        :nobody -> {[], nil, nil, nil}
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
        system: system,
        expected_time: phase.expected_time,
        at: now
      })

    :ok = d.work.save(tx, work)

    about = %{case: c, work: work}

    created =
      Context.emit(
        ctx,
        tx,
        "WorkCreated",
        "work:#{work.id}",
        c.area,
        %{title: work.title, priority: work.priority},
        about
      )

    :ok = NoticeQueue.phase(d, tx, created, c, work)

    if assignees != [],
      do:
        Context.emit(
          ctx,
          tx,
          "WorkAssigned",
          "work:#{work.id}",
          c.area,
          %{to: assignees},
          about
        )

    {Case.open_step(c, phase.name, work.id, by, now), work, notify}
  end

  defp fill(nil, _name, _max), do: nil
  defp fill(text, name, max), do: text |> String.replace("{case}", name) |> String.slice(0, max)

  def emit(ctx, tx, type, %Case{} = c, data),
    do: Context.emit(ctx, tx, type, "case:#{c.id}", c.area, data, %{case: c})

  # ── how a case is shown ─────────────────────────────────────────────────────

  @doc "The number of the approved version that rules each workflow of `areas`, in one read."
  def live_numbers(_d, []), do: %{}

  def live_numbers(%Deps{} = d, areas) do
    d.scope
    |> d.workflows.list_versions(%{areas: areas, states: [:approved]})
    |> Enum.group_by(& &1.workflow_id, & &1.number)
    |> Map.new(fn {id, numbers} -> {id, Enum.max(numbers)} end)
  end

  @doc "Whether an open case follows a version earlier than the one that rules (WF67)."
  def behind?(%Case{state: :open} = c, live), do: c.version < Map.get(live, c.workflow_id, 0)
  def behind?(%Case{}, _live), do: false

  @doc """
  A case in a list: where it stands, whether late, blocked or behind and who it waits for (WF31, WF67).
  `live` comes from `live_numbers/2`; `named`, from `named_by/2`, holds what the cases of a list stand on,
  and without it each thing is read on its own.
  """
  def summary(%Deps{} = d, %Case{} = c, live, named \\ nil) do
    behind = if behind?(c, live), do: %{behind: true}, else: %{}
    summary_of(c) |> Map.merge(standing(d, c, named)) |> Map.merge(behind)
  end

  @doc """
  The works of the phase of the open cases among `cases`, their versions when a work is blocked and the
  external systems they wait for, each read once (PF36).
  """
  def named_by(%Deps{} = d, cases) do
    ids =
      for %{state: :open, stalled: nil, steps: steps} <- cases,
          %{work_id: id} <- [List.last(steps)],
          do: id

    works = Map.new(d.work.get_many(d.scope, ids), &{&1.id, &1})

    versions =
      for %{state: :open, version_id: id, steps: steps} <- cases,
          %{work_id: work} <- [List.last(steps)],
          match?(%{state: :blocked}, works[work]),
          uniq: true,
          do: id

    system? = Enum.any?(Map.values(works), &(&1.assignees == [] and is_binary(&1.system)))

    %{
      works: works,
      versions: Map.new(versions, &{&1, d.workflows.get_version(d.scope, &1)}),
      systems: if(system?, do: Map.new(d.external_systems.list(d.scope), &{&1.id, &1}), else: %{})
    }
  end

  defp standing(d, %Case{state: :open, stalled: nil} = c, named) do
    with %{work_id: id} <- List.last(c.steps),
         %Work{} = work <- work_of(d, id, named) do
      %{
        delayed: Work.late?(work, Context.now(d)) || nil,
        blocked: work.state == :blocked || nil,
        waits_for: waits_for(d, c, work, named)
      }
      |> Context.compact()
    else
      _ -> %{}
    end
  end

  defp standing(d, %Case{state: :open} = c, _named),
    do: %{waits_for: holder(Context.must_area(d, c.area).owner)}

  defp standing(_d, %Case{}, _named), do: %{}

  defp work_of(d, id, nil), do: d.work.get(d.scope, id)
  defp work_of(_d, id, named), do: named.works[id]

  # a blocked phase waits for who its handoff names, else for the owner of the area
  defp waits_for(d, c, %{state: :blocked} = work, named) do
    case blocked_phase(d, c, work.phase, named) do
      %{blocked_handoff: %{} = handoff} -> holder(escalation(d, c.area, handoff))
      _ -> holder(Context.must_area(d, c.area).owner)
    end
  end

  defp waits_for(d, _c, work, named), do: holders_of(d, work, named)

  defp blocked_phase(d, c, name, nil), do: phase(d, d.scope, c, name)
  defp blocked_phase(_d, c, name, named), do: Flow.find(named.versions[c.version_id].phases, name)

  defp holders_of(_d, %{assignees: [], role: role}, _named) when is_binary(role),
    do: %{role: role}

  defp holders_of(d, %{assignees: [], system: id}, nil) when is_binary(id),
    do: %{system: system_ref(d, id)}

  defp holders_of(_d, %{assignees: [], system: id}, named) when is_binary(id),
    do: %{system: system_named(id, named.systems[id])}

  defp holders_of(_d, %{assignees: assignees}, _named),
    do: %{people: Enum.map(assignees, & &1.id)}

  # XP2: an external system is named to whoever sees the workflow, as in its `notifies`
  defp system_ref(_d, nil), do: nil

  defp system_ref(d, id), do: system_named(id, d.external_systems.get(d.scope, id))

  defp system_named(id, system) do
    named = %{id: id, name: (system && system.name) || id}

    if system && system.waits_confirmation,
      do: Map.put(named, :waits_confirmation, true),
      else: named
  end

  defp holder("role:" <> _ = role), do: %{role: role}
  defp holder(id), do: %{people: [id]}

  defp summary_of(%Case{} = c) do
    c
    |> Map.take([:id, :area, :workflow_id, :version, :name, :state, :phase, :stalled])
    |> Map.merge(%{author: c.author, created_at: c.created_at, ended_at: c.ended_at})
    |> Context.compact()
  end

  @doc """
  A case with every phase it reached: the work, who has it, who closed and approved it and how long it took
  (WF21). What hangs from it and the claims its works left, only those the actor sees (`Hanging`).

  `titles` are the types whose attachments come with their title (and state); `history_titles` gives them to
  the `attached` and `detached` entries of the history too.
  """
  def view(%Deps{} = d, actor, %Case{} = c, titles \\ [], history_titles \\ false) do
    works = Map.new(d.work.get_many(d.scope, Enum.map(c.steps, & &1.work_id)), &{&1.id, &1})
    now = Context.now(d)
    loaded = Hanging.load(d, refs(c, works))

    Map.merge(summary(d, c, live_numbers(d, [c.area])), %{
      reason: c.reason,
      steps: Enum.map(c.steps, &step_view(d, actor, &1, works[&1.work_id], now, c, loaded)),
      attachments: attachments_seen(d, actor, c, loaded, titles),
      history: history_seen(d, actor, c, loaded, if(history_titles, do: titles, else: []))
    })
    |> Context.compact()
  end

  # everything the view names, so that it is read with one query per type
  defp refs(c, works) do
    hung = for a <- c.attachments, do: {a.type, a.id}

    told =
      for %{kind: kind, detail: %{type: type, id: id}} <- c.history,
          kind in [:attached, :detached],
          do: {type, id}

    left = for {_, %{result: %{claim_id: id}}} <- works, do: {:claim, id}
    hung ++ told ++ left
  end

  defp attachments_seen(d, actor, c, loaded, titles) do
    c.attachments
    |> Enum.flat_map(fn a ->
      case Hanging.seen(d, actor, loaded, a.type, a.id) do
        {:ok, id, thing} -> [Map.merge(%{a | id: id}, Hanging.told(a.type, thing, titles))]
        :error -> []
      end
    end)
    # entities that hung apart and were merged are one
    |> Enum.uniq_by(&{&1.type, &1.id})
  end

  defp history_seen(d, actor, c, loaded, titles) do
    Enum.flat_map(c.history, fn
      %{kind: kind, detail: %{type: type, id: id} = detail} = entry
      when kind in [:attached, :detached] ->
        case Hanging.seen(d, actor, loaded, type, id) do
          {:ok, shown, thing} ->
            detail = Map.merge(%{detail | id: shown}, Hanging.told(type, thing, titles))
            [%{entry | detail: detail}]

          :error ->
            []
        end

      entry ->
        [entry]
    end)
  end

  @doc "The phases of the version the case was born with, for a screen to draw them (WF32)."
  def diagram(%Deps{} = d, %Case{version_id: id}) do
    version = d.workflows.get_version(d.scope, id)

    %{
      name: version.name,
      phases:
        Enum.map(WorkflowSupport.named(d, version.phases), fn phase ->
          phase
          |> Map.take([
            :name,
            :next,
            :branches,
            :blocked_exit,
            :blocked_handoff,
            :responsible,
            :closes,
            :expected_time,
            :on_overdue,
            :requires_approval
          ])
          |> Context.compact()
        end)
    }
  end

  defp step_view(d, actor, step, work, now, c, loaded) do
    # a step still open counts up to now, or to when the case ended
    until = step.closed_at || c.ended_at || now

    step
    |> Map.delete(:was)
    |> Map.merge(work_facts(d, actor, work, loaded))
    |> Map.put(:duration_seconds, DateTime.diff(until, step.opened_at))
    |> Map.put(:late, (work && Work.was_late?(work, now)) || nil)
    |> Context.compact()
  end

  # what the step reads from its work: where it is, who has it and the claim it left
  defp work_facts(_d, _actor, nil, _loaded), do: %{}

  defp work_facts(d, actor, work, loaded),
    do: %{
      state: work.state,
      assignees: Enum.map(work.assignees, & &1.id),
      role: work.role,
      system: system_ref(d, work.system),
      claim_id: seen_claim(d, actor, work.result, loaded)
    }

  defp seen_claim(d, actor, %{claim_id: id}, loaded) do
    if match?({:ok, _, _}, Hanging.seen(d, actor, loaded, :claim, id)), do: id
  end

  defp seen_claim(_d, _actor, _result, _loaded), do: nil
end

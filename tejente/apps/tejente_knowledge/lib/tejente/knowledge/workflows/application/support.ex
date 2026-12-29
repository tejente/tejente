defmodule Tejente.Knowledge.Workflows.Application.Support do
  @moduledoc false
  # What the use cases of workflows share (ADR-080): who sees one (its area and, until a version was
  # approved, being who wrote it or who approves), the check of the phases and the shape shown.
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Follows.Domain.Events
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.{Phases, Workflow, WorkflowVersion}

  @doc "The area when the actor sees it; the same `area_not_found` for a missing area and a hidden one."
  def area!(%Deps{} = d, actor, id) do
    if !id or !Context.can_see_area?(d, actor, id),
      do: Context.fail!(:area_not_found, "Area #{id} not found")

    Context.must_area(d, id)
  end

  @doc "Whether the actor approves in the area: the owner, or a delegate with that action."
  def approver?(%Deps{} = d, actor, area),
    do: d.access.can_decide?(d.scope, actor, area, "approve")

  @doc "Who sees a version that is not approved: its author and who approves in the area."
  def reviewer?(%Deps{} = d, actor, %{author: author, area: area}),
    do: author == actor.id or approver?(d, actor, area)

  @doc "Whether the actor sees this version: an approved one, or what `reviewer?/3` gives."
  def version_seen?(%Deps{} = d, actor, version),
    do: version.state == :approved or reviewer?(d, actor, version)

  @doc """
  The workflow and its versions when the actor knows it exists (WF5): they see its area and either
  a version of it was approved or they are who may see what is not; else nil.
  """
  def seen(%Deps{} = d, actor, id, reader) do
    # no id holds a NUL, and Postgres raises when asked for one
    with %Workflow{} = workflow <-
           id && not String.contains?(id, <<0>>) && d.workflows.get(reader, id),
         true <- Context.can_see_area?(d, actor, workflow.area),
         versions = d.workflows.versions(reader, workflow.id),
         true <- public?(versions) or Enum.any?(versions, &reviewer?(d, actor, &1)) do
      {workflow, versions}
    else
      _ -> nil
    end
  end

  defp public?(versions), do: WorkflowVersion.live(versions) != nil

  @doc """
  Whether the news of a version is for this actor (WF5): that it was proposed or rejected is told only to who
  sees that version; anything else to whoever sees the workflow.
  """
  def told_version?(%Deps{} = d, actor, type, version_id)
      when type in ["WorkflowProposed", "WorkflowRejected"] do
    version = version_id && d.workflows.get_version(d.scope, version_id)
    version != nil and version_seen?(d, actor, version)
  end

  def told_version?(_d, _actor, _type, _version_id), do: true

  @doc "The open workflow of an area the actor sees, with its versions; raises for a hidden area or none."
  def of_area!(%Deps{} = d, actor, id) do
    area = area!(d, actor, id)

    d.scope
    |> d.workflows.list(%{areas: [area.id], states: Workflow.open_states()})
    |> Enum.find_value(&seen(d, actor, &1.id, d.scope)) ||
      Context.fail!(:not_found, "Area #{area.id} has no workflow")
  end

  def visible!(%Deps{} = d, actor, id, reader),
    do: seen(d, actor, id, reader) || Context.fail!(:not_found, "Workflow #{id} not found")

  @doc "WF3: the phases of a workflow of `area`, checked; raises naming the phase at fault."
  def phases!(%Deps{} = d, area, raw),
    do: Context.ok!(Phases.validate(raw, &responsible(d, area, &1)))

  # XP1: a system is a responsible by the rules it is told by (XN2)
  defp responsible(d, area, %{system: id}) do
    available = available_systems(d, area)

    if Enum.any?(available, &(&1.id == id)),
      do: :ok,
      else:
        {:error,
         "#{id} is not an external system available in area #{area}. Available: #{listed(available)}"}
  end

  defp responsible(d, _area, %{role: role}) do
    if d.access.role?(d.scope, role),
      do: :ok,
      else: {:error, "#{role} does not exist in this network"}
  end

  defp responsible(d, _area, responsible) do
    id = responsible[:person] || responsible[:agent_of]

    case Context.resolve(d, id) do
      nil -> {:error, "#{id} is not a member of this network"}
      %{kind: :person} -> :ok
      _ -> {:error, "#{id} is not a person"}
    end
  end

  @doc "The external systems that may be told of what is in `area` now (XN2), in the order registered."
  def available_systems(%Deps{} = d, area),
    do: Enum.filter(d.external_systems.list(d.scope), &ExternalSystem.allows?(&1, area))

  @doc """
  XN1, XN2: `notifies` checked against the systems available in the area, the events of cases and works and
  the phases of the version itself. A system that is pending, disabled, unknown or not allowed the area is
  refused alike, with those there are.
  """
  def notifies!(_d, _area, raw, _phases) when raw in [nil, []], do: []

  def notifies!(%Deps{} = d, area, raw, phases) do
    available = available_systems(d, area)
    ids = MapSet.new(available, & &1.id)
    names = Enum.map(phases, & &1.name)

    entries = Enum.map(raw, &notify!(&1, ids, available, area, names))

    if length(Enum.uniq_by(entries, & &1.system)) < length(entries),
      do: Context.fail!(:invalid_input, "notifies names each system once")

    entries
  end

  @doc """
  The `notifies` a new version keeps from `live` without naming it, checked again: one whose system is not
  available any more is refused saying which, since nothing of what was sent names it.
  """
  def kept_notifies!(%Deps{} = d, area, live, phases) do
    available = available_systems(d, area)
    ids = MapSet.new(available, & &1.id)

    case Enum.reject(live.notifies, &MapSet.member?(ids, &1.system)) do
      [] ->
        notifies!(d, area, live.notifies, phases)

      gone ->
        names = Map.new(d.external_systems.list(d.scope), &{&1.id, &1.name})
        which = Enum.map_join(gone, ", ", &"#{&1.system} (#{names[&1.system]})")

        Context.fail!(
          :invalid_input,
          "This update keeps the notifies of version #{live.number}, and #{which} is not available " <>
            "in area #{area} any more. Send notifies again, the whole list without it ([] tells " <>
            "nobody). Available: #{listed(available)}"
        )
    end
  end

  defp notify!(%{} = given, ids, available, area, names) do
    id = given[:system]

    if not MapSet.member?(ids, id), do: unavailable!(area, available)

    events = given[:events]

    if events in [nil, []],
      do: Context.fail!(:invalid_input, "notifies: events needs at least one {event, phases}")

    events = Enum.map(events, &notified!(&1, names))

    case events -- Enum.uniq_by(events, & &1.event) do
      [] -> %{system: id, events: events}
      [twice | _] -> Context.fail!(:invalid_input, "notifies: #{twice.event} appears once")
    end
  end

  defp unavailable!(area, available),
    do:
      Context.fail!(
        :invalid_input,
        "notifies can only name an external system available in area #{area}. " <>
          "Available: #{listed(available)}"
      )

  defp listed([]), do: "none"
  defp listed(systems), do: Enum.map_join(systems, ", ", &"#{&1.id} (#{&1.name})")

  defp notified!(%{} = given, names) do
    name = given[:event]
    spec = Events.fetch(name)

    if is_nil(spec) or not spec.phases? do
      told = for %{phases?: true, name: known} <- Events.all(), do: known

      Context.fail!(
        :invalid_input,
        "notifies: unknown event #{name}. The events are: #{Enum.join(told, ", ")}"
      )
    end

    %{event: name, phases: notified_phases!(name, given[:phases], names)}
  end

  defp notified_phases!(_event, nil, _names), do: nil

  defp notified_phases!(event, [], _names),
    do:
      Context.fail!(
        :invalid_input,
        "notifies: #{event}: phases is empty; leave it out for every phase"
      )

  defp notified_phases!(event, wanted, names) do
    wanted
    |> Enum.map(fn phase ->
      Enum.find(names, &Work.same_phase?(&1, phase)) ||
        Context.fail!(
          :invalid_input,
          "notifies: #{event}: the version has no phase #{phase}. Its phases: " <>
            Enum.join(names, ", ")
        )
    end)
    |> Enum.uniq()
  end

  @doc "Refuses a text that carries what the area does not keep (WF9), saying which kind."
  def forbidden!(%Deps{} = d, area, %WorkflowVersion{} = version) do
    text = version |> WorkflowVersion.texts() |> Enum.reject(&is_nil/1) |> Enum.join("\n")

    case d.forbidden.detect(text, area.policy.forbidden_data) do
      [] ->
        :ok

      [f | _] ->
        Context.fail!(
          :forbidden_data,
          ~s|Forbidden data (#{f.rule}): "#{f.match}". Area #{area.id} does not keep it: take it out of the workflow|
        )
    end
  end

  def emit(ctx, tx, type, %Workflow{} = workflow, data),
    do: Context.emit(ctx, tx, type, "workflow:#{workflow.id}", workflow.area, data)

  # ── how it is shown ─────────────────────────────────────────────────────────

  @doc """
  The template as the actor may see it (WF1, WF2): `version` and `phases` are the approved ones, only
  while it is `active`; `pending` is what waits, only for its author and who approves.
  """
  def view(%Deps{} = d, actor, %Workflow{} = w, versions) do
    approved = WorkflowVersion.live(versions)
    live = if w.state == :active, do: approved
    pending = waiting(d, actor, w, versions)
    last = List.last(versions)

    %{
      id: w.id,
      area: w.area,
      owner: owner(d, w.area),
      state: w.state,
      # never a version that was not approved, but for who may see it (WF5): a workflow that never
      # had one is seen only by them
      name: (approved || pending || last).name,
      author: w.author,
      created_at: w.created_at,
      updated_at: w.updated_at,
      reason: reason(w, last),
      pending: pending && pending_view(d, pending)
    }
    |> Map.merge(live_view(d, live))
    |> Context.compact()
  end

  # what waits, when the actor may see it
  defp waiting(d, actor, workflow, versions) do
    with true <- Workflow.open?(workflow),
         %WorkflowVersion{} = pending <- WorkflowVersion.pending(versions),
         true <- reviewer?(d, actor, pending) do
      pending
    else
      _ -> nil
    end
  end

  # why it is closed: the archive's reason, or that of the rejected first version
  defp reason(%Workflow{state: :rejected}, last), do: last.reason
  defp reason(%Workflow{reason: reason}, _last), do: reason

  defp live_view(_d, nil), do: %{}

  defp live_view(d, live),
    do: %{
      notifies: notifies_view(d, live),
      description: live.description,
      version: live.number,
      version_id: live.id,
      approved_by: live.decided_by,
      approved_at: live.decided_at,
      phases: phases_view(d, live.phases)
    }

  # who approves reads which systems a version tells, by name, and of what (XN3)
  defp notifies_view(_d, %{notifies: []}), do: nil

  defp notifies_view(d, %{notifies: notifies}) do
    names = Map.new(d.external_systems.list(d.scope), &{&1.id, &1.name})

    Enum.map(notifies, fn %{system: id, events: events} ->
      %{system: id, name: names[id], events: Enum.map(events, &Context.compact/1)}
      |> Context.compact()
    end)
  end

  defp pending_view(d, v),
    do:
      Context.compact(%{
        notifies: notifies_view(d, v),
        version_id: v.id,
        version: v.number,
        name: v.name,
        description: v.description,
        author: v.author,
        created_at: v.created_at,
        phases: phases_view(d, v.phases)
      })

  # XP2: a phase of an external system names it
  defp phases_view(d, phases),
    do: Enum.map(named(d, phases), &(&1 |> Map.from_struct() |> Context.compact()))

  @doc "The phases with each system that is responsible of one by its name too."
  def named(%Deps{} = d, phases) do
    Enum.map(phases, fn
      %{responsible: %{system: id}} = phase ->
        system = d.external_systems.get(d.scope, id)
        %{phase | responsible: %{system: id, name: (system && system.name) || id}}

      phase ->
        phase
    end)
  end

  @doc "A workflow in a list: no phases, only how many."
  def summary(%Deps{} = d, actor, %Workflow{} = w, versions) do
    view = view(d, actor, w, versions)

    view
    |> Map.take([:id, :area, :owner, :state, :name, :version])
    |> Map.merge(
      Context.compact(%{
        phases: view[:phases] && length(view.phases),
        pending_version_id: view[:pending] && view.pending.version_id
      })
    )
  end

  defp owner(d, area_id) do
    area = d.areas.get(d.scope, area_id)
    area && area.owner
  end
end

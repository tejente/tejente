defmodule Tejente.Knowledge.Pending.Application.Sources.Workflow do
  @moduledoc """
  WF8: the versions of workflow templates (`wfv_…`) that wait in the areas the actor approves. XN3: each one
  says which external systems would get case data, and which would stop getting it, against the version in
  force; by name, never by address. The events go in the summary only while it stays one short line.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Workflows.Domain.WorkflowVersion

  # with more characters than this, the summary names the systems without their events
  @room 320

  @impl true
  def type, do: :workflow

  @impl true
  def permission, do: "knowledge.workflow.read"

  @impl true
  def events,
    do: ~w(WorkflowProposed WorkflowApproved WorkflowRejected WorkflowArchived)

  @impl true
  def items(d, q, only) do
    for version <- versions(d, q, Query.deciding(d, q, "approve"), only),
        Context.can_see_area?(d, q.actor, version.area) do
      %Item{
        type: :workflow,
        id: version.id,
        area: version.area,
        since: version.created_at,
        urgency: :blocks,
        raw: version
      }
    end
  end

  defp versions(_d, _q, [], _only), do: []

  defp versions(d, _q, areas, :all),
    do: d.workflows.list_versions(d.scope, %{areas: areas, states: [:pending]})

  defp versions(d, _q, areas, items) do
    for %{id: id} <- items,
        version = d.workflows.get_version(d.scope, id),
        version && version.state == :pending && version.area in areas,
        do: version
  end

  @impl true
  def present(d, _q, items) do
    names = names(d, items)

    for %{raw: v} = item <- items do
      {label, line} =
        if v.number == 1,
          do: {:workflow_proposal, "New workflow in #{v.area}: #{v.name}"},
          else: {:workflow_change, "Change of workflow in #{v.area}: #{v.name}"}

      line = PendingSource.line("#{line} (version #{v.number}, #{length(v.phases)} phases)")
      systems = systems(d, v, names)
      view = %{label: label, text: v.name, open: {:decide, nil}}

      %{
        item
        | summary: summary(line, systems),
          view: if(systems == [], do: view, else: Map.put(view, :systems, systems)),
          closes_with:
            PendingSource.closes("decide", "approve", %{"ids" => [item.id]}, ["requestId"], %{
              other_actions: ["reject"]
            })
      }
    end
  end

  defp names(_d, []), do: %{}
  defp names(d, _items), do: Map.new(d.external_systems.list(d.scope), &{&1.id, &1.name})

  # what the version tells and what the one in force told and it no longer does, by name
  defp systems(d, v, names) do
    live = WorkflowVersion.live(d.workflows.versions(d.scope, v.workflow_id))
    before = if live, do: Map.new(live.notifies, &{&1.system, &1.events}), else: %{}
    now = MapSet.new(v.notifies, & &1.system)

    told =
      Enum.map(v.notifies, fn %{system: id, events: events} ->
        system(names, id, change(before[id], events), events)
      end)

    removed =
      for {id, events} <- before, id not in now, do: system(names, id, :removed, events)

    told ++ Enum.sort_by(removed, & &1.name)
  end

  defp system(names, id, change, events),
    do: %{name: names[id] || id, change: change, events: Enum.map(events, &event/1)}

  defp change(nil, _events), do: :added

  defp change(before, events) do
    if MapSet.new(before, &event/1) == MapSet.new(events, &event/1), do: :told, else: :changed
  end

  defp event(%{event: name} = event) do
    case event[:phases] do
      phases when phases in [nil, []] -> name
      phases -> "#{name} [#{Enum.join(phases, ", ")}]"
    end
  end

  defp summary(line, []), do: line

  defp summary(line, systems) do
    full = "#{line}. #{said(systems, true)}"
    if String.length(full) <= @room, do: full, else: "#{line}. #{said(systems, false)}"
  end

  @verbs %{
    added: "adds",
    told: "tells",
    changed: "changes the events of",
    removed: "no longer tells"
  }

  defp said(systems, events?) do
    parts =
      Enum.map_join(systems, "; ", fn %{name: name, change: change} = system ->
        detail =
          if events? and change != :removed, do: " (#{Enum.join(system.events, ", ")})", else: ""

        "#{@verbs[change]} #{String.replace(name, ~r/\s+/u, " ")}#{detail}"
      end)

    if Enum.all?(systems, &(&1.change == :removed)),
      do: "No longer tells: " <> Enum.map_join(systems, ", ", & &1.name),
      else: "Data leaves the network: " <> parts
  end
end

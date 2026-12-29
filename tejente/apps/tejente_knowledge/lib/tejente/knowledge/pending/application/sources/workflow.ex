defmodule Tejente.Knowledge.Pending.Application.Sources.Workflow do
  @moduledoc """
  WF8: the versions of workflow templates (`wfv_…`) that wait in the areas the actor approves. XN3: each one
  says which external systems would get case data, and which would stop getting it, against the version in
  force; by name, never by address. The summary stays one short line: it gives up the events first, then
  says how many more systems there are, and never that data leaves. The view holds them all.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Workflows.Domain.WorkflowVersion

  # what a long name of a workflow keeps of the summary when systems have to be said
  @line_kept 60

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
    lives = lives(d, items)
    names = names(d, Enum.map(items, & &1.raw) ++ Map.values(lives))

    for %{raw: v} = item <- items do
      {label, line} =
        if v.number == 1,
          do: {:workflow_proposal, "New workflow in #{v.area}: #{v.name}"},
          else: {:workflow_change, "Change of workflow in #{v.area}: #{v.name}"}

      line = PendingSource.line("#{line} (version #{v.number}, #{length(v.phases)} phases)")
      systems = systems(v, lives[v.workflow_id], names)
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

  # workflow id => its version in force, read once, and only when a change waits
  defp lives(d, items) do
    case for(%{raw: v} <- items, v.number > 1, do: v.area) do
      [] ->
        %{}

      areas ->
        d.scope
        |> d.workflows.list_versions(%{areas: Enum.uniq(areas), states: [:approved]})
        |> Enum.group_by(& &1.workflow_id)
        |> Map.new(fn {id, versions} -> {id, WorkflowVersion.live(versions)} end)
    end
  end

  defp names(d, versions) do
    if Enum.all?(versions, &(&1.notifies == [])),
      do: %{},
      else: Map.new(d.external_systems.list(d.scope), &{&1.id, &1.name})
  end

  # what the version tells and what the one in force told and it no longer does, by name
  defp systems(v, live, names) do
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
    limit = PendingSource.summary_length()
    part = said(systems, limit - 2 - min(String.length(line), @line_kept))
    "#{cut(line, limit - 2 - String.length(part))}. #{part}"
  end

  defp cut(line, room) do
    if String.length(line) > room, do: String.slice(line, 0, room - 1) <> "…", else: line
  end

  @verbs %{added: "adds", told: "tells", changed: "changes the events of"}

  # the fullest way of saying them that fits in `room`
  defp said(systems, room) do
    leaves? = Enum.any?(systems, &(&1.change != :removed))
    head = if leaves?, do: "Data leaves the network: ", else: "No longer tells: "
    count = length(systems)

    full = fn -> head <> list(systems, leaves?, true) end
    named = fn -> head <> list(systems, leaves?, false) end

    some =
      for n <- (count - 1)..1//-1,
          do: fn ->
            head <> list(Enum.take(systems, n), leaves?, false) <> "; and #{count - n} more"
          end

    Enum.find_value([full, named] ++ some, fn way ->
      text = way.()
      if String.length(text) <= room, do: text
    end) || head <> if(count == 1, do: "1 system", else: "#{count} systems")
  end

  defp list(systems, leaves?, events?) do
    Enum.map_join(systems, if(leaves?, do: "; ", else: ", "), fn %{change: change} = system ->
      name = String.replace(system.name, ~r/\s+/u, " ")

      cond do
        not leaves? -> name
        change == :removed -> "no longer tells #{name}"
        events? -> "#{@verbs[change]} #{name} (#{Enum.join(system.events, ", ")})"
        true -> "#{@verbs[change]} #{name}"
      end
    end)
  end
end

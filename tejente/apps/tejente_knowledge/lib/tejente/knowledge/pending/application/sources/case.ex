defmodule Tejente.Knowledge.Pending.Application.Sources.Case do
  @moduledoc """
  PN26: the stuck cases (`Case.stuck_phase/1`, ADR-087) of the areas the actor decides, closed with
  `case-resume`. As `case-get`, it needs the key to read workflows and works. An area being retired takes no
  write, so neither `case-resume` nor `case-cancel` would work: its cases are not listed.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.Context

  @impl true
  def type, do: :case

  @impl true
  def permission, do: "knowledge.workflow.read"

  # a phase work closed without advancing tells no case event, only `WorkClosed`
  @impl true
  def events,
    do: ~w(CaseStarted CaseAdvanced CaseStalled CaseResumed CaseUpgraded
         CaseFinished CaseCancelled WorkClosed)

  @impl true
  def items(d, q, only) do
    areas =
      if Query.may?(q, "knowledge.work.read"),
        do: Query.deciding(d, q, "approve") -- retiring(d),
        else: []

    for c <- cases(d, areas, only),
        Context.can_see_area?(d, q.actor, c.area),
        {:ok, phase, since} <- [Case.stuck_phase(c)] do
      %Item{
        type: :case,
        id: c.id,
        area: c.area,
        since: since,
        urgency: :blocks,
        raw: {c, phase}
      }
    end
  end

  defp retiring(d),
    do: for(area <- d.areas.tree(d.scope, nil), area.status == :retiring, do: area.id)

  defp cases(_d, [], _only), do: []

  defp cases(d, areas, :all), do: d.cases.list(d.scope, %{areas: areas, states: [:open]})

  defp cases(d, areas, items) do
    for %{id: id} <- items,
        c = d.cases.get(d.scope, id),
        c && c.area in areas,
        do: c
  end

  @impl true
  def present(_d, _q, items) do
    for %{raw: {c, phase}} = item <- items do
      {label, line} =
        if c.stalled,
          do: {:case_stalled, "Stalled case #{c.name}: nobody to do phase #{phase}"},
          else: {:case_stopped, "Case #{c.name} stopped on phase #{phase}"}

      %{
        item
        | summary: PendingSource.line(line),
          view: %{label: label, text: c.name, open: {:case, c.id}},
          closes_with:
            PendingSource.closes("workflow", "case-resume", %{"id" => c.id}, ["requestId"], %{
              other_actions: ["case-cancel"]
            })
      }
    end
  end
end

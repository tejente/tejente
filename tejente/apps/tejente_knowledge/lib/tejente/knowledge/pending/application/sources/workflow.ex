defmodule Tejente.Knowledge.Pending.Application.Sources.Workflow do
  @moduledoc """
  WF8: the versions of workflow templates (`wfv_…`) that wait in the areas the actor approves.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.Context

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
  def present(_d, _q, items) do
    for %{raw: v} = item <- items do
      {label, line} =
        if v.number == 1,
          do: {:workflow_proposal, "New workflow in #{v.area}: #{v.name}"},
          else: {:workflow_change, "Change of workflow in #{v.area}: #{v.name}"}

      %{
        item
        | summary:
            PendingSource.line("#{line} (version #{v.number}, #{length(v.phases)} phases)"),
          view: %{label: label, text: v.name, open: {:decide, nil}},
          closes_with:
            PendingSource.closes("decide", "approve", %{"ids" => [item.id]}, ["requestId"], %{
              other_actions: ["reject"]
            })
      }
    end
  end
end

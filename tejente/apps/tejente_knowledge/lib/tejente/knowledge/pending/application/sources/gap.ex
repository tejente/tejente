defmodule Tejente.Knowledge.Pending.Application.Sources.Gap do
  @moduledoc """
  The open gaps, and those the use predicted and assigned to an area, of the areas where the actor closes
  gaps (`ReviewQueue`). A gap belongs to an area, not to a person.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.ReviewQueue

  @impl true
  def type, do: :gap

  @impl true
  def permission, do: "knowledge.claim.explore"

  @impl true
  def events,
    do: ~w(GapRegistered GapRepeated GapPredicted GapPromoted GapAssigned GapProposed GapResolved
         GapClosed GapReopened EntityDeleted)

  @impl true
  def items(d, q, only) do
    gaps = gaps(d, Query.deciding(d, q, "close_gap"), only)
    since = PendingSource.first_events(d, "gap", Enum.map(gaps, & &1.id))

    for g <- gaps do
      %Item{
        type: :gap,
        id: g.id,
        area: g.area,
        since: since[g.id] && since[g.id].at,
        urgency: :normal,
        raw: g
      }
    end
  end

  @states [:open, :predicted]

  defp gaps(d, areas, :all), do: ReviewQueue.open_gaps(d, areas, @states, %{vector: false})

  defp gaps(d, areas, items) do
    for %{id: id} <- items,
        gap = d.gaps.get(d.scope, id),
        gap && gap.state in @states && gap.area in areas,
        do: gap
  end

  @impl true
  def present(_d, _q, items) do
    for %{raw: gap} = item <- items do
      %{
        item
        | summary: PendingSource.line(gap.question),
          view: %{label: :gap, text: gap.question, open: {:decide, "sin-respuesta"}},
          closes_with:
            PendingSource.closes(
              "decide",
              "close_gap",
              %{"ids" => [item.id]},
              ["requestId", "closeReason"],
              %{or_propose: %{"resolvesGap" => item.id}}
            )
      }
    end
  end
end

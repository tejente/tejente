defmodule Tejente.Knowledge.Pending.Application.Sources.Decision do
  @moduledoc """
  The proposals, changes, moves and disputes of the areas the actor decides (`ReviewQueue`: as owner, or an
  agent through a delegation). The proposals of a page that `decide` takes together say so (PN8, DQ4).
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.ReviewQueue

  @impl true
  def type, do: :decision

  @impl true
  def permission, do: "knowledge.claim.explore"

  @impl true
  def events,
    do: ~w(ProposalCreated ClaimPublished ClaimRejected ClaimMoved VersionApproved ClaimArchived
         ClaimsMerged DisputeOpened DisputeEvidenceAdded DisputeEscalated DisputeResolved EntityDeleted
         ClaimArchiveUndone ClaimRejectionUndone)

  @impl true
  def items(d, q, only) do
    areas = Query.deciding(d, q, "approve")
    proposals = proposals(d, q, areas, only)
    disputes = disputes(d, q, areas, only)
    proposed = PendingSource.first_events(d, "claim", Enum.map(proposals, & &1.id))

    disputed =
      PendingSource.first_events(d, "dispute", Enum.map(disputes, fn {x, _} -> x.id end))

    Enum.map(proposals, &item(&1.id, &1.area, proposed[&1.id], {:proposal, &1})) ++
      for {x, claim} <- disputes,
          do: item(x.id, claim.area, disputed[x.id], {:dispute, x, claim})
  end

  defp proposals(d, q, areas, :all), do: ReviewQueue.open_proposals(d, q.actor, areas)

  defp proposals(d, q, areas, items) do
    seen = ReviewQueue.visible_all(d, q.actor, Enum.map(items, & &1.id))

    for %{id: id} <- items,
        claim = seen[id],
        claim && claim.state == :proposed && claim.area in areas,
        do: claim
  end

  defp disputes(d, q, areas, :all), do: ReviewQueue.open_disputes(d, q.actor, areas)

  defp disputes(d, q, areas, items) do
    found = d.scope |> d.disputes.get_many(Enum.map(items, & &1.id)) |> Map.new(&{&1.id, &1})
    seen = ReviewQueue.visible_all(d, q.actor, Enum.map(Map.values(found), & &1.claim))

    for %{id: id} <- items,
        x = found[id],
        x && x.open,
        claim = seen[x.claim],
        claim && claim.area in areas,
        do: {x, claim}
  end

  defp item(id, area, event, raw),
    do: %Item{
      type: :decision,
      id: id,
      area: area,
      since: event && event.at,
      urgency: :blocks,
      raw: raw
    }

  @impl true
  def present(d, _q, items) do
    batch = Decide.batchable(d, for(%{raw: {:proposal, claim}} <- items, do: claim))

    Enum.map(items, &describe(&1, batch))
  end

  defp describe(%{raw: {:proposal, claim}} = item, batch) do
    closes =
      decide(item.id, "approve", ["reject"])

    closes =
      if item.id in batch and match?([_, _ | _], batch),
        do: Map.merge(closes, %{batch: true, batch_ids: batch}),
        else: closes

    %{
      item
      | summary: PendingSource.line("#{label(claim.kind)}: #{claim.text}"),
        view:
          view(if(claim.kind in [:change, :move], do: claim.kind, else: :proposal), claim.text),
        closes_with: closes
    }
  end

  defp describe(%{raw: {:dispute, dispute, claim}} = item, _batch) do
    %{
      item
      | summary: PendingSource.line("Dispute (#{dispute.type}): #{claim.text}"),
        view: %{label: :dispute, text: claim.text, open: {:decide, "disputas"}},
        closes_with: decide(item.id, "approve", upholds(dispute))
    }
  end

  # A duplicate is upheld with `merge` on the claim: `decide` refuses to archive its dispute.
  defp upholds(%{type: :duplicate}), do: []
  defp upholds(_dispute), do: ["archive"]

  defp decide(id, action, others),
    do:
      PendingSource.closes("decide", action, %{"ids" => [id]}, ["requestId"], %{
        other_actions: others
      })

  defp view(label, text), do: %{label: label, text: text, open: {:decide, "propuestas"}}

  defp label(:change), do: "Change"
  defp label(:move), do: "Move"
  defp label(_new), do: "Proposal"
end

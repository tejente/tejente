defmodule Tejente.Knowledge.Pending.Application.Sources.Expiring do
  @moduledoc "The claims of the areas the actor renews that expired or are inside the warning (`ReviewQueue`)."
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.ReviewQueue

  @impl true
  def type, do: :expiring

  @impl true
  def permission, do: "knowledge.claim.explore"

  @impl true
  def events,
    do:
      ~w(ClaimPublished VersionApproved ClaimRenewed ClaimExpiryWarned ClaimExpired ClaimArchived
         ClaimMarkedSuspect SuspicionCleared ClaimMoved ClaimsMerged DisputeOpened DisputeResolved EntityDeleted
         ClaimArchiveUndone)

  @impl true
  def items(d, q, only) do
    claims = claims(d, q, Query.deciding(d, q, "renew"), only)
    first = PendingSource.first_events(d, "claim", Enum.map(claims, & &1.id))

    for c <- claims do
      since = ReviewQueue.expiry_since(d, c, first[c.id])

      %Item{
        type: :expiring,
        id: c.id,
        area: c.area,
        since: since,
        urgency: :expires,
        expires_at: c.valid_until || since,
        raw: c
      }
    end
  end

  @impl true
  def next_change(d, q),
    do: ReviewQueue.next_expiring(d, q.actor, Query.deciding(d, q, "renew"), q.now)

  defp claims(d, q, areas, :all), do: ReviewQueue.expiring_claims(d, q.actor, areas, q.now)

  defp claims(d, q, areas, items) do
    claims = d.claims.get_many(d.scope, Enum.map(items, & &1.id))
    ReviewQueue.expiring_of(d, q.actor, areas, q.now, claims)
  end

  @impl true
  def present(_d, _q, items) do
    for %{raw: claim} = item <- items do
      %{
        item
        | summary: PendingSource.line(claim.text),
          view: %{label: :expiring, text: claim.text, open: {:decide, "caducan"}},
          closes_with:
            PendingSource.closes("decide", "renew", %{"ids" => [item.id]}, ["requestId"], %{
              other_actions: ["archive"]
            })
      }
    end
  end
end

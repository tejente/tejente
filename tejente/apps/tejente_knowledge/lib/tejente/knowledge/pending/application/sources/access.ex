defmodule Tejente.Knowledge.Pending.Application.Sources.Access do
  @moduledoc """
  PN21: the pending access requests (`areq_…`) of the areas the actor decides, never its own. Who asked and
  what for reach only who decides (AR2).
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.Pending.Application.PendingSource
  alias Tejente.Knowledge.Pending.Domain.Item

  @impl true
  def type, do: :access

  @impl true
  def permission, do: "knowledge.access.read"

  # `AccessCancelled` is not a domain event: cancelling leaves it in the queue of the trays (PN20). A change of
  # who decides is in the fingerprint of the tray.
  @impl true
  def events,
    do:
      ~w(AccessRequested AccessGranted AccessRejected AccessRevoked AccessExpired AccessCancelled)

  @impl true
  def items(d, q, only) do
    for request <- requests(d, q, only), request.requester != q.actor.id do
      %Item{
        type: :access,
        id: request.id,
        area: request.area,
        since: request.created_at,
        urgency: :blocks,
        raw: request
      }
    end
  end

  # Every area, seen or not: who decides a request is told of it without seeing the area.
  defp decided(d, q),
    do: for(a <- d.areas.tree(d.scope, nil), Support.decides?(d, q.actor, a.id), do: a.id)

  defp requests(d, q, :all) do
    case decided(d, q) do
      [] -> []
      areas -> d.access_requests.list_requests(d.scope, %{areas: areas, states: [:pending]})
    end
  end

  defp requests(d, q, items) do
    areas = decided(d, q)

    for %{id: id} <- items,
        request = d.access_requests.get_request(d.scope, id),
        request && request.state == :pending && request.area in areas,
        do: request
  end

  @impl true
  def present(_d, _q, items) do
    for %{raw: r} = item <- items do
      %{
        item
        | summary:
            PendingSource.line("#{r.requester} asks to #{r.level} area #{r.area}: #{r.reason}"),
          view: %{
            label: :access,
            text: r.reason,
            by: r.requester,
            level: r.level,
            area: r.area,
            open: {:decide, nil}
          },
          closes_with:
            PendingSource.closes("decide", "approve", %{"ids" => [item.id]}, ["requestId"], %{
              other_actions: ["reject"]
            })
      }
    end
  end
end

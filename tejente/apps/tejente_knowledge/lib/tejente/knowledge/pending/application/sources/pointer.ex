defmodule Tejente.Knowledge.Pending.Application.Sources.Pointer do
  @moduledoc """
  PN23: what of the pointers of the areas the actor approves waits for it: proposed pointers (`pointer_…`),
  proposed changes of instructions (`ptrr_…`) and active pointers marked broken or stale (PT30), each as
  visible as `pointer get` makes it (PT9). The notice the network sent the owner about a broken or stale one,
  and the gap an unanswered one opened, are the same matter (PN6): the item covers them.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Handoffs.Application.Support, as: HandoffSupport
  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Application.Sources.Handoff
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Pointers.Domain.Pointer

  @day 86_400

  @impl true
  def type, do: :pointer

  @impl true
  def permission, do: "knowledge.pointer.read"

  # The freshness of the network, which no event tells, is in the fingerprint of the tray; what goes stale by
  # the clock, in `next_change/2`.
  @impl true
  def events,
    do:
      ~w(PointerProposed PointerRevised PointerApproved PointerRejected PointerRetired PointerBroken
         PointerStale PointerVerified EntityUpdated EntityMerged EntityDeleted GapRegistered GapClosed
         GapResolved) ++ Handoff.events()

  @impl true
  def items(d, q, only) do
    found = pointers(d, q, Query.deciding(d, q, "approve"), only)

    # the handoffs are read only when a broken or stale pointer could have a notice among them
    notices =
      if Enum.any?(found, &match?({:pointer, %{state: :active}}, &1)),
        do: notices(d, q, only),
        else: %{}

    Enum.map(found, &item(d, &1, notices))
  end

  # `{:pointer, pointer}` or `{:revision, revision, pointer}` of what waits.
  defp pointers(_d, _q, [], _only), do: []

  defp pointers(d, q, areas, :all) do
    proposed = d.pointers.list(d.scope, %{areas: areas, states: [:proposed]})
    active = d.pointers.list(d.scope, %{areas: areas, states: [:active]})
    unhealthy = Enum.filter(active, &unhealthy?(d, &1))
    pending = d.pointers.list_revisions(d.scope, %{areas: areas, states: [:pending]})

    by_id = Map.new(active, &{&1.id, &1})
    revised = for r <- pending, pointer = by_id[r.pointer_id], do: {r, pointer}
    seen? = seen(d, q, proposed ++ unhealthy ++ Enum.map(revised, &elem(&1, 1)))

    waiting = for p <- proposed ++ unhealthy, seen?.(p), do: {:pointer, p}
    revisions = for {r, pointer} <- revised, seen?.(pointer), do: {:revision, r, pointer}

    waiting ++ revisions
  end

  # the items of a tray, their objects read at once and answered in their order
  defp pointers(d, q, areas, items) do
    {ids, revision_ids} =
      items |> Enum.map(& &1.id) |> Enum.split_with(&String.starts_with?(&1, "pointer_"))

    revisions = by_id(d.pointers.get_revisions(d.scope, revision_ids))
    wanted = ids ++ Enum.map(Map.values(revisions), & &1.pointer_id)
    pointers = by_id(d.pointers.get_many(d.scope, Enum.uniq(wanted)))
    seen? = seen(d, q, Map.values(pointers))

    Enum.flat_map(items, fn %{id: id} ->
      found =
        case revisions[id] do
          nil -> waiting(d, pointers[id])
          r -> revision(r, pointers[r.pointer_id])
        end

      for entry <- found,
          p = elem(entry, tuple_size(entry) - 1),
          p.area in areas,
          seen?.(p),
          do: entry
    end)
  end

  defp by_id(items), do: Map.new(items, &{&1.id, &1})

  defp waiting(_d, nil), do: []

  defp waiting(d, p),
    do: if(p.state == :proposed or unhealthy?(d, p), do: [{:pointer, p}], else: [])

  defp revision(%{state: :pending} = r, %{state: :active} = p), do: [{:revision, r, p}]
  defp revision(_revision, _pointer), do: []

  # `Support.visible?/4` of each of `pointers`, with their destinations read at once.
  defp seen(d, q, pointers) do
    ids = pointers |> Enum.map(& &1.destination) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    destinations = by_id(d.entities.get_many(d.scope, ids))
    &Support.visible_to?(d, q.actor, &1, destinations[&1.destination])
  end

  defp unhealthy?(d, p), do: Support.health(d, p) in [:broken, :stale]

  defp item(_d, {:revision, r, p}, _notices),
    do: %Item{
      type: :pointer,
      id: r.id,
      area: p.area,
      since: r.created_at,
      urgency: :blocks,
      raw: {:change, p}
    }

  defp item(_d, {:pointer, %{state: :proposed} = p}, _notices),
    do: %Item{
      type: :pointer,
      id: p.id,
      area: p.area,
      since: p.created_at,
      urgency: :blocks,
      raw: {:proposal, p}
    }

  defp item(d, {:pointer, p}, notices) do
    base = %Item{
      type: :pointer,
      id: p.id,
      area: p.area,
      since: nil,
      urgency: :blocks,
      covers: covers(p, notices)
    }

    case Support.health(d, p) do
      :broken ->
        %{base | since: p.broken_at, raw: {:broken, p}}

      :stale ->
        at = stale_at(d, p)
        %{base | since: at, urgency: :expires, expires_at: at, raw: {:stale, p}}
    end
  end

  # The instant it went stale: the first second past the freshness of the network (PT30).
  defp stale_at(d, p),
    do: DateTime.add(Pointer.fresh_since(p), d.config.pointer_freshness_days * @day + 1, :second)

  defp covers(%{episode: nil}, _notices), do: []

  defp covers(%{episode: episode} = p, notices) do
    told =
      for h <- Map.get(notices, p.area, []),
          DateTime.compare(h.created_at, episode.since) != :lt,
          String.contains?(hd(h.messages).text, "(#{p.id})"),
          do: {:handoff, h.id}

    if episode.gap_id, do: [{:gap, episode.gap_id} | told], else: told
  end

  # `%{area => [handoff]}`: the notices of the network anchored to an area that wait for this key.
  defp notices(d, q, only) do
    if Query.may?(q, Handoff.permission()) do
      system = HandoffSupport.system_id()

      waiting =
        for {%{sender: ^system, anchor: %{type: :area, id: id}} = h, _area} <-
              Handoff.waiting(d, q, Handoff.covered(d, q, only)),
            do: {id, h}

      Enum.group_by(waiting, &elem(&1, 0), &elem(&1, 1))
    else
      %{}
    end
  end

  # The clock alone turns a fresh pointer stale.
  @impl true
  def next_change(d, q) do
    areas = Query.deciding(d, q, "approve")

    healthy =
      for p <- d.pointers.list(d.scope, %{areas: areas, states: [:active]}),
          Support.health(d, p) == :ok,
          do: p

    seen? = seen(d, q, healthy)

    for(p <- healthy, seen?.(p), do: stale_at(d, p))
    |> Enum.min(DateTime, fn -> nil end)
  end

  @impl true
  def present(_d, _q, items) do
    for %{raw: {label, p}} = item <- items do
      %{
        item
        | summary: PendingSource.line("#{said(label)}: #{p.name}"),
          view: %{label: :"pointer_#{label}", text: p.name, open: {:pointer, p.id}},
          closes_with: closes(label, item.id)
      }
    end
  end

  defp said(:proposal), do: "Pointer proposal"
  defp said(:change), do: "Change of pointer instructions"
  defp said(:broken), do: "Broken pointer"
  defp said(:stale), do: "Pointer not verified in time"

  defp closes(label, id) when label in [:proposal, :change],
    do:
      PendingSource.closes("decide", "approve", %{"ids" => [id]}, ["requestId"], %{
        other_actions: ["reject"]
      })

  defp closes(_health, id),
    do:
      PendingSource.closes("pointer", "verify", %{"id" => id}, ["requestId", "outcome"], %{
        other_actions: ["revise", "retire"]
      })
end

defmodule Tejente.Knowledge.Pointers.Application.Answers do
  @moduledoc """
  The pointers that travel with knowledge (PT20–PT22, ADR-062): what `search`, `get_claim` and `entity get` add.
  Only active pointers the actor sees (their area and their destination: what is invisible does not exist), with
  the instructions of the last approved revision and the `instruction` for the kind of the destination. A
  destination that was merged is the entity that survived.
  """
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Pointers.Domain.{AnswerInstruction, Pointer, PointerRevision}
  alias Tejente.Knowledge.Shared.Application.Deps

  @limit 5

  @doc """
  `%{claim_id => [pointer]}` for the claims that have any pointer the actor sees, at most 5 each, in the order
  they were linked. A claim with none is not in the map. It reads the links, their pointers, their destinations
  and their revisions once each, however many the claims.
  """
  @spec for_claims(Deps.t(), map(), [String.t()]) :: %{String.t() => [map()]}
  def for_claims(%Deps{} = d, actor, ids) do
    links = d.pointers.links_from(d.scope, :claim, ids)
    pointers = pointers(d, links, [])
    entities = entities(d, Map.values(pointers), %{})

    shown =
      links
      |> seen(d, actor, pointers, entities)
      |> Enum.group_by(fn {link, _pointer} -> link.from_id end)
      |> Enum.map(fn {id, pairs} -> {id, Enum.take(pairs, @limit)} end)

    views = views(d, for({_id, pairs} <- shown, {_link, pointer} <- pairs, do: pointer), entities)

    for {id, pairs} <- shown,
        list = linked_views(pairs, views),
        list != [],
        into: %{},
        do: {id, list}
  end

  @doc """
  The pointers of an entity card: those the entity is linked to (with its note) and those it is the destination
  of; `relations` says which (`linked`, `destination`). The second are asked for by destination: the entity and
  those merged into it.
  """
  @spec for_entity(Deps.t(), map(), Entity.t()) :: [map()]
  def for_entity(%Deps{} = d, actor, %Entity{} = entity) do
    links = d.pointers.links_from(d.scope, :entity, [entity.id])

    aimed =
      d.pointers.list(d.scope, %{
        states: [:active],
        destinations: [entity.id | Entity.absorbed(entity)]
      })

    pointers = pointers(d, links, aimed)
    entities = entities(d, Map.values(pointers), %{entity.id => entity})
    linked = seen(links, d, actor, pointers, entities)
    entities = with_survivors(d, entities, Enum.map(aimed, & &1.destination))

    aimed =
      Enum.filter(aimed, fn pointer ->
        visible?(d, actor, pointer, entities) and
          resolve(entities, pointer.destination).id == entity.id
      end)

    views = views(d, Enum.map(linked, &elem(&1, 1)) ++ aimed, entities)

    linked = for view <- linked_views(linked, views), do: Map.put(view, :relations, [:linked])

    destination =
      for pointer <- aimed,
          view = views[pointer.id],
          do: Map.put(view, :relations, [:destination])

    destinations = MapSet.new(destination, & &1.id)

    linked =
      Enum.map(linked, fn view ->
        if view.id in destinations,
          do: %{view | relations: [:linked, :destination]},
          else: view
      end)

    listed = MapSet.new(linked, & &1.id)
    linked ++ Enum.reject(destination, &(&1.id in listed))
  end

  # The pointers of the links, by id: those in `known` are not read again.
  defp pointers(d, links, known) do
    known = by_id(known)
    missing = for %{pointer_id: id} <- links, not is_map_key(known, id), uniq: true, do: id
    Map.merge(known, by_id(d.pointers.get_many(d.scope, missing)))
  end

  # The destinations of the active pointers, by id, over those already `known`.
  defp entities(d, pointers, known) do
    missing =
      for %Pointer{state: :active, destination: id} <- pointers,
          id != nil,
          not is_map_key(known, id),
          uniq: true,
          do: id

    Map.merge(known, by_id(d.entities.get_many(d.scope, missing)))
  end

  # `{link, pointer}` of the links whose pointer is active and the actor sees, in the order given.
  defp seen(links, d, actor, pointers, entities) do
    for link <- links,
        %Pointer{state: :active} = pointer <- [pointers[link.pointer_id]],
        visible?(d, actor, pointer, entities),
        do: {link, pointer}
  end

  defp visible?(d, actor, pointer, entities),
    do: Support.visible_to?(d, actor, pointer, entities[pointer.destination])

  defp linked_views(pairs, views) do
    for {link, pointer} <- pairs, view = views[pointer.id] do
      if link.use_note, do: Map.put(view, :use_note, link.use_note), else: view
    end
  end

  # `%{pointer_id => view}`, with no note of use: their revisions and, for those whose destination was merged,
  # the entities that survived, read once for all. A pointer with no approved instructions, which an active one
  # never is, has none.
  defp views(d, pointers, entities) do
    pointers = Enum.uniq_by(pointers, & &1.id)

    revisions =
      d.scope
      |> d.pointers.revisions_of(Enum.map(pointers, & &1.id))
      |> Enum.group_by(& &1.pointer_id)

    entities = with_survivors(d, entities, Enum.map(pointers, & &1.destination))

    for pointer <- pointers,
        revision = PointerRevision.current(Map.get(revisions, pointer.id, [])),
        into: %{},
        do: {pointer.id, view(d, pointer, revision, resolve(entities, pointer.destination))}
  end

  # One read for each step of the longest chain of merges, none when nothing was merged.
  defp with_survivors(d, entities, ids) do
    next = for id <- ids, %Entity{merged_into: into} <- [entities[id]], into, uniq: true, do: into

    case Enum.reject(next, &is_map_key(entities, &1)) do
      [] when next == [] ->
        entities

      missing ->
        entities = Map.merge(entities, by_id(d.entities.get_many(d.scope, missing)))
        with_survivors(d, entities, next)
    end
  end

  defp resolve(entities, id) do
    case Map.fetch!(entities, id) do
      %Entity{merged_into: nil} = entity -> entity
      %Entity{merged_into: into} -> resolve(entities, into)
    end
  end

  defp by_id(items), do: Map.new(items, &{&1.id, &1})

  # A broken pointer is still shown, but with no way to the data (PT31); a stale one says to check it first.
  defp healthy(view, d, pointer, :broken) do
    area = d.areas.get(d.scope, pointer.area)

    view
    |> Map.delete(:instructions)
    |> Map.merge(%{
      status: :broken,
      broken_reason: pointer.broken_reason,
      instruction: AnswerInstruction.broken(pointer.id, area && area.owner)
    })
  end

  defp healthy(view, d, pointer, :stale) do
    days = d.config.pointer_freshness_days
    text = AnswerInstruction.stale(view.instruction, pointer.id, days)
    Map.merge(view, %{status: :stale, instruction: text})
  end

  defp healthy(view, _d, _pointer, _health), do: view

  defp view(d, pointer, revision, destination) do
    shown = PointerRevision.view(revision)

    instructions =
      Map.take(shown, [:personal_data | PointerRevision.fields()])

    %{
      id: pointer.id,
      name: pointer.name,
      description: pointer.description,
      kind: destination.kind,
      destination: %{id: destination.id, name: destination.name, type: destination.type},
      instructions: instructions,
      instruction:
        AnswerInstruction.build(
          Support.profile(destination),
          Map.from_struct(destination),
          instructions
        )
    }
    |> healthy(d, pointer, Support.health(d, pointer))
    |> Map.reject(fn {_k, v} -> is_nil(v) end)
  end
end

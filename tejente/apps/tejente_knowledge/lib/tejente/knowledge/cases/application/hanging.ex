defmodule Tejente.Knowledge.Cases.Application.Hanging do
  @moduledoc false
  # What hangs from a case (WF19, WF69-WF73): reads the things named with one query per type, and says which of
  # them the actor sees, with the id each is shown by. Who sees each one is asked to the module that owns it.
  # A case keeps ids only, so what was deleted is simply not there.
  alias Tejente.Knowledge.Documents.Application.Source
  alias Tejente.Knowledge.Entities.Application.Support, as: Entities
  alias Tejente.Knowledge.Entities.Application.Targets
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Pointers.Application.Support, as: Pointers
  alias Tejente.Knowledge.Shared.Application.Deps

  @types [:claim, :document, :pointer, :work, :gap, :entity]

  def types, do: @types

  @doc "The things of `refs` (`{type, id}`) that exist, to ask `seen/5` about them."
  def load(%Deps{} = d, refs) do
    ids =
      refs
      |> Enum.uniq()
      |> Enum.group_by(fn {type, _} -> type end, fn {_, id} -> id end)

    pointers = read(d, d.pointers, ids[:pointer])
    destinations = for {_, %{destination: id}} <- pointers, is_binary(id), do: id

    %{
      claim: read(d, d.claims, ids[:claim]),
      document: read(d, d.documents, ids[:document]),
      pointer: pointers,
      work: read(d, d.work, ids[:work]),
      gap: read(d, d.gaps, ids[:gap]),
      entity: entities(d, Enum.uniq(destinations ++ (ids[:entity] || [])), %{})
    }
  end

  defp read(_d, _store, nil), do: %{}
  defp read(_d, _store, []), do: %{}
  defp read(d, store, ids), do: Map.new(store.get_many(d.scope, ids), &{&1.id, &1})

  # the entities asked and those they were merged into, one read for each step of the longest chain
  defp entities(_d, [], found), do: found

  defp entities(d, ids, found) do
    new = read(d, d.entities, ids)
    found = Map.merge(found, new)

    next =
      for {_, %Entity{merged_into: into}} <- new,
          into != nil,
          not is_map_key(found, into),
          do: into

    entities(d, Enum.uniq(next), found)
  end

  @doc """
  `{:ok, id, thing}` when the actor sees it: `id` is the survivor of a merged entity. `:error` for what is
  missing, deleted or hidden, alike.
  """
  def seen(%Deps{} = d, actor, loaded, :entity, id) do
    with %Entity{} = entity <- loaded.entity[id],
         true <- Entities.sees?(d, actor, entity) do
      case entity.merged_into do
        nil -> {:ok, entity.id, entity}
        into -> seen(d, actor, loaded, :entity, into)
      end
    else
      _ -> :error
    end
  end

  def seen(%Deps{} = d, actor, loaded, type, id) when type in @types do
    with %{} = thing <- loaded[type][id],
         true <- sees?(d, actor, type, thing, loaded) do
      {:ok, id, thing}
    else
      _ -> :error
    end
  end

  def seen(_d, _actor, _loaded, _type, _id), do: :error

  defp sees?(d, actor, type, thing, _loaded) when type in [:claim, :work, :gap],
    do: Targets.sees?(d, actor, type, thing)

  defp sees?(d, actor, :document, document, _loaded),
    do: Source.readable_document?(d, actor, document)

  defp sees?(d, actor, :pointer, pointer, loaded),
    do: Pointers.visible_to?(d, actor, pointer, loaded.entity[pointer.destination])

  @doc "What a reader is told of a thing they see: its title, and the state of a work or a gap."
  def told(type, thing, titles) do
    if type in titles, do: told(type, thing), else: %{}
  end

  defp told(:claim, claim), do: %{title: claim.text}
  defp told(:document, document), do: %{title: document.title}
  defp told(:pointer, pointer), do: %{title: pointer.name}
  defp told(:work, work), do: %{title: work.title, state: work.state}
  defp told(:gap, gap), do: %{title: gap.question, state: gap.state}
  defp told(:entity, entity), do: %{title: entity.name}
end

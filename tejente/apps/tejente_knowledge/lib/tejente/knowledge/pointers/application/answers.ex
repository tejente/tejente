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
  they were linked. A claim with none is not in the map.
  """
  @spec for_claims(Deps.t(), map(), [String.t()]) :: %{String.t() => [map()]}
  def for_claims(%Deps{} = d, actor, ids) do
    d.pointers.links_from(d.scope, :claim, ids)
    |> Enum.group_by(& &1.from_id)
    |> Enum.flat_map(fn {id, links} ->
      case links
           |> Stream.map(&linked(d, actor, &1))
           |> Stream.reject(&is_nil/1)
           |> Enum.take(@limit) do
        [] -> []
        views -> [{id, views}]
      end
    end)
    |> Map.new()
  end

  @doc """
  The pointers of an entity card: those the entity is linked to (with its note) and those it is the destination
  of; `relations` says which (`linked`, `destination`).
  """
  @spec for_entity(Deps.t(), map(), Entity.t()) :: [map()]
  def for_entity(%Deps{} = d, actor, %Entity{} = entity) do
    linked =
      for link <- d.pointers.links_from(d.scope, :entity, [entity.id]),
          view = linked(d, actor, link),
          do: Map.put(view, :relations, [:linked])

    destination =
      for pointer <- d.pointers.list(d.scope, %{states: [:active]}),
          Support.visible?(d, actor, pointer, d.scope),
          resolve(d, pointer.destination).id == entity.id,
          view = view(d, pointer, nil),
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

  defp linked(d, actor, link) do
    with %Pointer{state: :active} = pointer <- d.pointers.get(d.scope, link.pointer_id),
         true <- Support.visible?(d, actor, pointer, d.scope) do
      view(d, pointer, link.use_note)
    else
      _ -> nil
    end
  end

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

  defp resolve(d, id) do
    case d.entities.get(d.scope, id) do
      %Entity{merged_into: nil} = entity -> entity
      %Entity{merged_into: into} -> resolve(d, into)
    end
  end

  # `nil` for a pointer with no approved instructions, which an active one never is.
  defp view(d, pointer, use_note) do
    destination = resolve(d, pointer.destination)

    case PointerRevision.current(d.pointers.revisions(d.scope, pointer.id)) do
      nil ->
        nil

      revision ->
        shown = PointerRevision.view(revision)

        instructions =
          Map.take(shown, [:personal_data | PointerRevision.fields()])

        %{
          id: pointer.id,
          name: pointer.name,
          description: pointer.description,
          kind: destination.kind,
          use_note: use_note,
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
end

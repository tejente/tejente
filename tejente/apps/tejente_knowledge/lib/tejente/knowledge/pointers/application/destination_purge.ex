defmodule Tejente.Knowledge.Pointers.Application.DestinationPurge do
  @moduledoc """
  What deleting an entity does to the pointers whose destination it is (SPRINT-027, ADR-064), whatever their
  state: their links go, their vector goes, every revision loses its instructions (the `contact` of a person is
  personal data) and the pointer stays as a tombstone with no data (`Pointer.bury/3`). It runs inside the
  transaction of the deletion, under the locks of the areas of those pointers.
  """
  @behaviour Tejente.Knowledge.Entities.Domain.DestinationPurger

  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}

  @impl true
  def areas(d, reader, entity_ids),
    do: d |> aimed_at(reader, entity_ids) |> Enum.map(& &1.area) |> Enum.uniq()

  @impl true
  def purge(d, tx, %{entities: entity_ids, by: by, at: at}) do
    done =
      for pointer <- aimed_at(d, tx, entity_ids) do
        links = d.pointers.links_of(tx, pointer.id)

        for link <- links,
            do: :ok = d.pointers.delete_link(tx, pointer.id, link.from_type, link.from_id)

        revisions = d.pointers.revisions(tx, pointer.id)

        for revision <- revisions,
            do: :ok = d.pointers.save_revision(tx, PointerRevision.scrub(revision))

        :ok = d.pointers.save(tx, Pointer.bury(pointer, by, at))
        :ok = d.vectors.remove(tx, pointer.id)

        {%{
           id: pointer.id,
           area: pointer.area,
           unlinked: Enum.map(links, &%{type: &1.from_type, id: &1.from_id})
         }, Enum.map(revisions, & &1.id)}
      end

    {pointers, revisions} = Enum.unzip(done)
    %{pointers: pointers, revisions: Enum.concat(revisions)}
  end

  defp aimed_at(d, reader, entity_ids),
    do: Enum.filter(d.pointers.list(reader, %{}), &(&1.destination in entity_ids))
end

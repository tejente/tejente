defmodule Tejente.Knowledge.Search.Application.Doors do
  @moduledoc """
  Which areas are a door for an actor (DS2, DS5, ADR-068): the ones whose visibility is `discoverable` and
  that the actor cannot read.

  The retrieval that decides whether a question opens them belongs to `Search` (`would_answer/4`), so a
  door is exactly what an answer would have been: the same retrieval, the same states and scope, the same
  cut at `limit`. What comes out of it is reduced by `Tejente.Knowledge.Search.Domain.Door` to the area and its
  owner: nothing of the claim travels. An `invisible` area is never here, so a question that only lives in
  one answers exactly as if nothing existed there.
  """
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.Area

  @doc "The areas that are a door for the actor, narrowed to `only` when the question asked for some areas."
  @spec areas(Deps.t(), map(), [String.t()] | nil) :: [Area.t()]
  def areas(%Deps{} = d, actor, only) do
    d.areas.tree(d.scope, nil)
    |> Enum.filter(&door?(d, actor, &1.id))
    |> then(fn areas -> if only, do: Enum.filter(areas, &(&1.id in only)), else: areas end)
  end

  @doc "Whether the area exists for the actor only as a door (DS2)."
  @spec door?(Deps.t(), map(), String.t()) :: boolean()
  def door?(%Deps{} = d, actor, area_id), do: d.access.door?(d.scope, actor, area_id)
end

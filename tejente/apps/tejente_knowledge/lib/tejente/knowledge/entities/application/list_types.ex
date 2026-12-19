defmodule Tejente.Knowledge.Entities.Application.ListTypes do
  @moduledoc """
  entity types list (EN1): the types declared in the areas the actor sees, each with how many entities it has.
  `cmd`: `area` (optional). An area the actor cannot see is `area_not_found`, the same answer as for one that
  does not exist.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)

    areas =
      if cmd[:area] do
        [Support.area!(d, actor, cmd[:area]).id]
      else
        for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id
      end

    types =
      for type <- d.entities.list_types(d.scope, %{areas: areas}) do
        Support.type_view(type, d.entities.count_of_type(d.scope, type.area, type.name))
      end

    %{types: types}
  end
end

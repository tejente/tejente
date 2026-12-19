defmodule Tejente.Knowledge.Entities.Application.Catalog do
  @moduledoc """
  The catalog of entities (SPRINT-023, EN24): what kinds of thing exist in the areas the actor sees, and how
  many of each, so an agent that connects (`whoami`) or reads the map (`list_areas`) knows that there are
  clients, projects or systems to look for before it asks about them.

  Filtered by **who asks**, not by network: an area the actor cannot see is not in the catalog, and a type of
  that area is not either, not even with a zero. An area that declares no type is left out. A redirection of a
  merged entity is not counted. `cmd`: `area` (optional: only that one). Returns `{:ok, [area]}` sorted as the
  tree of areas, each `%{area, types: [%{name, kind, description, entities}]}` in the order the owner declared
  them.
  """
  alias Tejente.Knowledge.Entities.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, [map()]} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> catalog(d, actor_id, cmd) end)

  defp catalog(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)

    areas =
      if cmd[:area] do
        [Support.area!(d, actor, cmd[:area]).id]
      else
        for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id
      end

    types = d.entities.list_types(d.scope, %{areas: areas}) |> Enum.group_by(& &1.area)

    counted =
      d.scope |> d.entities.counts(areas) |> Map.new(&{{&1.area, &1.type}, &1.count})

    for area <- areas, declared = types[area], declared != nil do
      %{
        area: area,
        types:
          for type <- declared do
            %{
              name: type.name,
              kind: type.kind,
              description: type.description,
              entities: Map.get(counted, {area, type.name}, 0)
            }
          end
      }
    end
  end
end

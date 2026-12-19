defmodule Tejente.Knowledge.Graph.Application.AreaLinks do
  @moduledoc """
  area_links (web only, WB12, MG1): which areas depend on which, for the map. Counts the links
  between claims of different areas, as `from` depends on `to` (`depends_on`, `uses`, `applies`,
  `translates`), with sub-areas folded into their first-level area. A link through a claim or an
  area the actor cannot see is not shown but counted in `hidden`, so the picture is never smaller
  than it is (as `trace`). Links to external nodes and within one area are left out.

  `cmd`: `root`, to count instead the links between the children of that area, each with what is
  below it; links that leave the area are not of this picture.

  The store counts the links by the area and visibility of both ends, which is all that decides who
  sees them, so no claim is loaded (MG12).

  Returns `{:ok, %{links: [%{from, to, count}], hidden}}`, sorted by area pair, or
  `{:error, %DomainError{}}`. Read-only.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> links(d, actor_id, cmd) end)

  defp links(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    root = cmd[:root]

    if root && !d.areas.get(d.scope, root),
      do: Context.fail!(:not_found, "Area #{root} not found")

    parents = d.scope |> d.areas.tree(nil) |> Map.new(&{&1.id, &1.parent})

    between =
      for row <- d.graph.area_link_counts(d.scope, nil),
          from = folded(parents, row.from_area, root),
          to = folded(parents, row.to_area, root),
          from && to && from != to,
          do: Map.merge(row, %{from: from, to: to})

    # A sub-area may be more open than the area it is folded into, which is then not named.
    named =
      between
      |> Enum.flat_map(&[&1.from, &1.to])
      |> Enum.uniq()
      |> Enum.filter(&Context.can_see_area?(d, actor, &1))
      |> MapSet.new()

    {shown, hidden} =
      Enum.split_with(between, fn row ->
        row.from in named and row.to in named and
          sees?(d, actor, row.from_area, row.from_visibility) and
          sees?(d, actor, row.to_area, row.to_visibility)
      end)

    links =
      shown
      |> Enum.group_by(&{&1.from, &1.to}, & &1.count)
      |> Enum.sort()
      |> Enum.map(fn {{from, to}, counts} -> %{from: from, to: to, count: Enum.sum(counts)} end)

    %{links: links, hidden: Enum.sum_by(hidden, & &1.count)}
  end

  # The child of `root` (`nil`: the first-level area) that `area` is or hangs from, or `nil` when
  # it is not below `root`.
  defp folded(parents, area, root) do
    case Map.get(parents, area) do
      ^root -> area
      nil -> nil
      parent -> folded(parents, parent, root)
    end
  end

  # what `can_see?` reads of a claim
  defp sees?(d, actor, area, visibility),
    do: Context.can_see?(d, actor, %{area: area, context: [], visibility: visibility})
end

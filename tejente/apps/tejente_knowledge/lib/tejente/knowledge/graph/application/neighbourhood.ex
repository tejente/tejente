defmodule Tejente.Knowledge.Graph.Application.Neighbourhood do
  @moduledoc """
  neighbourhood (web only, MG5): a claim in the centre with up to three claims it relies on (`up`)
  and three that rely on it (`down`), ranked by how many claims the actor can see depending on each;
  the rest are summarised by area. A neighbour the actor cannot see is counted in `hidden` and never
  named, nor is its area; one of an area the actor does not read (invisible or a door) is not there at
  all, not even counted (ADR-071). External nodes are not claims, so they are not neighbours.

  A hub can have thousands of dependents: only the centre and the claims shown are loaded whole. The
  rest is their area and visibility and one grouped count.

  `cmd`: `id` and `per_side` (1–3, default 3). Returns `{:ok, %{centre, up, down}}`: `centre` is a
  claim (`id`, `text`, `type`, `state`, `owner`, `area`, `source`, `valid_until`, `version`); each side is
  `%{shown, total, by_area: [%{area, count}], hidden}`, `shown` being claims with `link` (the type of
  their link to the centre) and `dependents`. Read-only, no events.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_per_side 3
  @strip [:id, :text, :type, :state, :owner, :area, :source, :valid_until, :version]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> neighbourhood(d, actor_id, cmd) end)

  defp neighbourhood(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    per_side = per_side!(cmd[:per_side] || @max_per_side)
    centre = d.claims.get(d.scope, cmd.id)

    unless centre && Context.can_see?(d, actor, centre),
      do: Context.fail!(:not_found, "Claim #{cmd.id} not found")

    %{
      centre: Map.take(centre, @strip),
      up: side(d, actor, cmd.id, :up, per_side),
      down: side(d, actor, cmd.id, :down, per_side)
    }
  end

  defp per_side!(n) when is_integer(n) and n in 1..@max_per_side, do: n

  defp per_side!(_),
    do: Context.fail!(:invalid_input, "per_side must be between 1 and #{@max_per_side}")

  defp side(d, actor, id, direction, per_side) do
    links =
      d.graph.walk(d.scope, id, %{direction: direction, depth: 1, types: nil})
      |> Map.new(&{&1.node, &1.via.type})

    unread = Context.unread_areas(d, actor)

    neighbours =
      d.scope |> d.claims.facets(Map.keys(links)) |> Enum.reject(&(&1.area in unread))

    visible = Enum.filter(neighbours, visible?(d, actor, neighbours))
    dependents = dependents(d, actor, Enum.map(visible, & &1.id))

    {shown, rest} =
      visible
      |> Enum.sort_by(&{-Map.get(dependents, &1.id, 0), &1.id})
      |> Enum.split(per_side)

    %{
      shown: load(d, shown, links, dependents),
      total: length(neighbours),
      by_area: by_area(rest),
      hidden: length(neighbours) - length(visible)
    }
  end

  # Visibility depends only on the area and the claim's `visibility` (D4): ask once per pair.
  defp visible?(d, actor, facets) do
    seen =
      facets
      |> Enum.uniq_by(&{&1.area, &1.visibility})
      |> Map.new(
        &{{&1.area, &1.visibility},
         Context.can_see?(d, actor, %{area: &1.area, visibility: &1.visibility})}
      )

    &Map.fetch!(seen, {&1.area, &1.visibility})
  end

  defp dependents(d, actor, ids) do
    degrees = d.graph.in_degrees(d.scope, ids)
    visible? = visible?(d, actor, degrees |> Map.values() |> Enum.concat())

    Map.new(degrees, fn {node, groups} ->
      {node, groups |> Enum.filter(visible?) |> Enum.sum_by(& &1.count)}
    end)
  end

  defp load(d, shown, links, dependents) do
    claims = d.claims.get_many(d.scope, Enum.map(shown, & &1.id))

    Enum.map(claims, fn claim ->
      claim
      |> Map.take(@strip)
      |> Map.merge(%{link: links[claim.id], dependents: Map.get(dependents, claim.id, 0)})
    end)
  end

  defp by_area(claims) do
    claims
    |> Enum.frequencies_by(& &1.area)
    |> Enum.map(fn {area, count} -> %{area: area, count: count} end)
    |> Enum.sort_by(&{-&1.count, &1.area})
  end
end

defmodule Tejente.Knowledge.Graph.Application.FindPaths do
  @moduledoc """
  find paths (web only, MG6): why one claim relies on another. Up to three shortest paths from
  `from` to `to`, following what each claim depends on, uses, applies or translates, through claims
  the actor can see. A path through a claim the actor cannot see is never shown nor its claims or
  areas named: it is counted in `hidden_paths` when it is no longer than the third path shown (with
  fewer than three shown, any up to the depth), and the count stops at ten (`more_hidden`). A claim of an
  area the actor does not read (invisible or a door) is not there at all: no path goes through it, shown
  or counted (ADR-071).
  External nodes are not claims, so no path goes through them.

  The search grows from both ends at once, one level of the smaller side at a time, and stops as
  soon as it has what it was asked for: it reads ids, areas and visibilities, and loads whole only
  the two ends and the claims of the paths shown (MG12).

  `cmd`: `from`, `to` (two different claims), `max` (1–3, default 3) and `depth` (links of a path,
  1–10, default 10). Returns `{:ok, %{from, to, paths: [%{steps, hops, areas, doubtful, weakest}],
  hidden_paths, more_hidden}}`. A step is a claim (`id`, `text`, `type`, `state`, `owner`, `area`,
  `source`, `valid_until`, `version`) and `link`, the type of its link to the next one (`nil` for
  the last). `areas` are in the order the path meets them, `doubtful` counts its suspect claims and
  `weakest` is the id of the step that expires first (`nil` when none expires). Read-only, no
  events.
  """
  alias Tejente.Knowledge.Graph.Domain.Paths
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_paths 3
  @max_depth 10
  @max_hidden 10
  # which link a step shows when more than one joins it to the next
  @types [:depends_on, :uses, :applies, :translates]
  @strip [:id, :text, :type, :state, :owner, :area, :source, :valid_until, :version]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> find(d, actor_id, cmd) end)

  defp find(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    max = bounded!(cmd[:max], @max_paths, "max")
    depth = bounded!(cmd[:depth], @max_depth, "depth")
    if cmd.from == cmd.to, do: Context.fail!(:invalid_input, "from and to must differ")
    [from, to] = Enum.map([cmd.from, cmd.to], &end!(d, actor, &1))

    search = %{
      from: from.id,
      to: to.id,
      max: max,
      depth: depth,
      up: side(from.id),
      down: side(to.id),
      links: %{},
      hidden: MapSet.new(),
      seen_by: %{},
      unread: Context.unread_areas(d, actor),
      met: false
    }

    {search, shown, bound} = grow(d, actor, search)
    {hidden, more?} = hidden(search, bound)

    %{
      from: Map.take(from, @strip),
      to: Map.take(to, @strip),
      paths: load(d, search.links, shown),
      hidden_paths: hidden,
      more_hidden: more?
    }
  end

  defp bounded!(nil, max, _name), do: max
  defp bounded!(n, max, _name) when is_integer(n) and n >= 1 and n <= max, do: n

  defp bounded!(_, max, name),
    do: Context.fail!(:invalid_input, "#{name} must be between 1 and #{max}")

  defp end!(d, actor, id) do
    claim = d.claims.get(d.scope, id)

    unless claim && Context.can_see?(d, actor, claim),
      do: Context.fail!(:not_found, "Claim #{id} not found")

    claim
  end

  defp side(start), do: %{frontier: [start], seen: MapSet.new([start]), levels: 0}

  # Every path of at most `up.levels + down.levels` links is made of links already read, so the
  # shortest ones are final as soon as there are `max` of them that short.
  defp grow(d, actor, s) do
    length = s.up.levels + s.down.levels
    complete? = length == s.depth or s.up.frontier == [] or s.down.frontier == []
    # with every link of one side read, what is read holds every path up to the depth
    length = if complete?, do: s.depth, else: length
    shown = if s.met and length > 0, do: visible_paths(s, length), else: []

    cond do
      Enum.count(shown) == s.max -> {s, shown, shown |> List.last() |> hops()}
      complete? -> {s, shown, s.depth}
      true -> grow(d, actor, expand(d, actor, s))
    end
  end

  defp visible_paths(s, length) do
    s.links
    |> Map.keys()
    |> Enum.reject(fn {a, b} -> MapSet.member?(s.hidden, a) or MapSet.member?(s.hidden, b) end)
    |> Paths.shortest(s.from, s.to, length)
    |> Enum.take(s.max)
  end

  defp hidden(%{met: false}, _bound), do: {0, false}

  defp hidden(s, bound) do
    found =
      s.links
      |> Map.keys()
      |> Paths.through(s.from, s.to, bound, s.hidden)
      |> Enum.take(@max_hidden + 1)
      |> Enum.count()

    {min(found, @max_hidden), found > @max_hidden}
  end

  # one level of the side with fewer nodes to follow
  defp expand(d, actor, s) do
    {key, direction, stop, other} =
      if length(s.up.frontier) <= length(s.down.frontier),
        do: {:up, :up, s.to, s.down},
        else: {:down, :down, s.from, s.up}

    side = Map.fetch!(s, key)

    rows =
      d.scope
      |> d.graph.frontier(side.frontier, direction, nil)
      |> Enum.reject(&(&1.area in s.unread))

    reached =
      rows
      |> Enum.map(&far(&1, direction))
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(side.seen, &1))

    side = %{
      seen: Enum.into(reached, side.seen),
      # a path ends at the other end: nothing beyond it is followed
      frontier: List.delete(reached, stop),
      levels: side.levels + 1
    }

    s
    |> see(d, actor, rows, direction)
    |> Map.put(key, side)
    |> Map.update!(:links, &add_links(&1, rows))
    |> Map.put(:met, s.met or Enum.any?(reached, &MapSet.member?(other.seen, &1)))
  end

  defp far(row, :up), do: row.to
  defp far(row, :down), do: row.from

  # Visibility depends only on the area and the claim's `visibility` (D4): ask once per pair.
  defp see(s, d, actor, rows, direction) do
    Enum.reduce(rows, s, fn row, s ->
      facet = {row.area, row.visibility}

      seen_by =
        Map.put_new_lazy(s.seen_by, facet, fn ->
          Context.can_see?(d, actor, %{area: row.area, visibility: row.visibility})
        end)

      hidden =
        if seen_by[facet], do: s.hidden, else: MapSet.put(s.hidden, far(row, direction))

      %{s | seen_by: seen_by, hidden: hidden}
    end)
  end

  defp add_links(links, rows) do
    Enum.reduce(rows, links, fn row, links ->
      Map.update(links, {row.from, row.to}, row.type, &first_type(&1, row.type))
    end)
  end

  defp first_type(a, b), do: Enum.find(@types, &(&1 in [a, b]))

  defp hops(nodes), do: length(nodes) - 1

  defp load(_d, _links, []), do: []

  defp load(d, links, paths) do
    claims =
      d.scope
      |> d.claims.get_many(paths |> Enum.concat() |> Enum.uniq())
      |> Map.new(&{&1.id, &1})

    Enum.map(paths, &path(&1, claims, links))
  end

  defp path(nodes, claims, links) do
    next = Enum.drop(nodes, 1) ++ [nil]

    steps =
      Enum.zip_with(nodes, next, fn id, to ->
        claims |> Map.fetch!(id) |> Map.take(@strip) |> Map.put(:link, links[{id, to}])
      end)

    %{
      steps: steps,
      hops: hops(nodes),
      areas: steps |> Enum.map(& &1.area) |> Enum.uniq(),
      doubtful: Enum.count(steps, &(&1.state == :suspect)),
      weakest: weakest(steps)
    }
  end

  defp weakest(steps) do
    case Enum.filter(steps, & &1.valid_until) do
      [] -> nil
      expiring -> Enum.min_by(expiring, & &1.valid_until, DateTime).id
    end
  end
end

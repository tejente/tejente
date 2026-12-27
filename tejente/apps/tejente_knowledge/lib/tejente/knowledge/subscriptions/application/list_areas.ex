defmodule Tejente.Knowledge.Subscriptions.Application.ListAreas do
  @moduledoc """
  list_areas: the map of areas the actor can see, with owners, rules and basic
  counts (ADR-012).

  `cmd`: `root`, `depth` (levels of sub-areas below the root or the top-level
  areas; default 1), `include_policy` and `counts` (`false` leaves them out: a form that only
  chooses an area does not pay for reading every claim).

  `opts`: `works: true` adds `open_works` to the counts (DG15): the standing works (open, in progress,
  blocked) of each area. The delivery edge asks for it only with a key that reads works.

  Returns `{:ok, [summary]}` sorted by level, then id; each summary carries
  `id`, `parent`, `level`, `owner`, `steward`, `write_policy`, `ttl`,
  `official_source`, `description` (only when the area has one), `counts` (`active`, `suspect`, `open_gaps`,
  `predicted_gaps`, `declared_gaps`, `with_aliases`) and, on request, `policy`. Or `{:error, %DomainError{}}`.
  `predicted_gaps` counts the gaps `likely_gaps` predicted for the area: open
  work for its owner that no `open_gaps` count shows (ADR-038). `with_aliases` counts
  the active claims search can match by a phrasing or the words of their source, not
  only by their own text (ADR-039).

  An area that is a door for the actor (DS7, ADR-068: `discoverable` and not readable) is listed with its
  name, its description when it has one, its owner and `visibility: "discoverable"`, and with no counts, no
  policy and no content. An `invisible` area is not listed at all, and a `root` that is invisible answers
  the same as one that does not exist.
  """
  alias Tejente.Knowledge.Search.Domain.Door
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, [map()]} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, opts \\ %{}),
    do: Context.run(fn -> list_areas(d, actor_id, cmd, opts) end)

  defp list_areas(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    max_depth = Map.get(cmd, :depth, 1)

    if not is_integer(max_depth) or max_depth < 0,
      do: Context.fail!(:invalid_input, "depth must be 0 or more")

    root = cmd[:root]

    if root && !known?(d, actor, root),
      do: Context.fail!(:not_found, "Area #{root} not found")

    areas = d.areas.tree(d.scope, root)
    by_id = Map.new(areas, &{&1.id, &1})

    visible = Enum.filter(areas, &visible?(d, actor, &1))
    doors = Enum.filter(areas, &door?(d, actor, &1.id))
    counts? = Map.get(cmd, :counts, true)

    # `false` leaves the counts out: nothing is read for them
    {held, aliases, gaps} = if counts?, do: tallies(d, actor, visible), else: {%{}, %{}, %{}}
    works = open_works(d, visible, counts? && opts[:works])

    visible
    |> Enum.map(&{&1, level_of(&1, by_id, root)})
    |> Enum.filter(fn {_a, level} -> level <= max_depth end)
    |> Enum.map(fn {a, level} ->
      summary = summary(a, level, cmd[:include_policy])

      if counts?,
        do:
          Map.put(
            summary,
            :counts,
            with_works(counts(a, held, gaps, Map.get(aliases, a.id, 0)), works, a.id)
          ),
        else: summary
    end)
    |> Kernel.++(
      for a <- doors,
          level = level_of(a, by_id, root),
          level <= max_depth,
          do: Door.view(a, level)
    )
    |> Enum.sort_by(&{&1.level, &1.id})
  end

  # One count for every area (loading the claims to count them does not scale, MG12), and only of what the
  # actor sees: a claim for a role they lack is not counted, so no count tells that it is there
  # (SPRINT-034). For who sees every claim these are the counts they always had.
  defp tallies(d, actor, visible) do
    ids = Enum.map(visible, & &1.id)
    sees? = &Context.can_see?(d, actor, %{area: &1.area, context: [], visibility: &1.visibility})

    held =
      for group <- d.claims.count_by_group(d.scope, ids, :area),
          sees?.(group),
          {state, n} <- group.counts_by_state,
          reduce: %{} do
        held -> Map.update(held, {group.area, state}, n, &(&1 + n))
      end

    aliases =
      for group <- d.lexical.claims_with_aliases(d.scope, ids), sees?.(group), reduce: %{} do
        aliases -> Map.update(aliases, group.area, group.count, &(&1 + group.count))
      end

    {held, aliases, gap_tallies(d, ids)}
  end

  # One read for every area (the map is read often), and only of the areas the actor sees: a work is seen by
  # who sees its area.
  defp open_works(d, visible, true),
    do: d.work.count_by_area(d.scope, Enum.map(visible, & &1.id), Work.standing())

  defp open_works(_d, _visible, _not_asked), do: nil

  defp with_works(counts, nil, _area), do: counts
  defp with_works(counts, works, area), do: Map.put(counts, :open_works, Map.get(works, area, 0))

  defp level_of(a, by_id, root) do
    if (a.id != root and a.parent) && Map.has_key?(by_id, a.parent),
      do: 1 + level_of(by_id[a.parent], by_id, root),
      else: 0
  end

  # An area the actor cannot see does not exist for them (ADR-025): a `root` that is invisible answers
  # the same as one that never was (DS7).
  defp known?(d, actor, id) do
    case d.areas.get(d.scope, id) do
      nil -> false
      area -> visible?(d, actor, area) or door?(d, actor, area.id)
    end
  end

  defp visible?(d, actor, a),
    do:
      Context.can_see?(d, actor, %{
        area: a.id,
        context: [],
        visibility: a.policy.default_visibility
      })

  defp door?(d, actor, area_id), do: d.access.door?(d.scope, actor, area_id)

  # One read for every area, as for the claims.
  defp gap_tallies(d, ids) do
    d.scope
    |> d.gaps.count_by_area(ids, [:open, :predicted])
    |> Map.new(&{{&1.area, &1.state}, &1})
  end

  defp gaps(tallies, a, state), do: Map.get(tallies, {a.id, state}, %{count: 0, declared: 0})

  defp counts(a, held, gaps, with_aliases) do
    %{
      active: Map.get(held, {a.id, :active}, 0),
      suspect: Map.get(held, {a.id, :suspect}, 0),
      open_gaps: gaps(gaps, a, :open).count,
      # those the use predicted for this area: suggestions its owner has to decide (ADR-038)
      predicted_gaps: gaps(gaps, a, :predicted).count,
      # what its owner declared the area should answer, still waiting for a claim (request 16)
      declared_gaps: gaps(gaps, a, :open).declared + gaps(gaps, a, :predicted).declared,
      with_aliases: with_aliases
    }
  end

  defp summary(a, level, include_policy) do
    summary = %{
      id: a.id,
      parent: a.parent,
      level: level,
      owner: a.owner,
      steward: a.steward,
      write_policy: a.policy.level,
      ttl: a.policy.ttl,
      official_source: !!a.policy.official_source
    }

    summary =
      if a.description, do: Map.put(summary, :description, a.description), else: summary

    if include_policy, do: Map.put(summary, :policy, a.policy), else: summary
  end
end

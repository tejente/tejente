defmodule Tejente.Knowledge.Search.Application.AreaOverview do
  @moduledoc """
  area_overview (web only, MG3): what there is inside an area, never claim by claim unless there are
  60 or fewer. Its groups are the sub-areas, or in a leaf area the tags (D1); `by: :tag` groups an
  area with sub-areas by the tags of what is below it. Claims are counted in SQL by area, tag and
  visibility and filtered with `can_see?`, so none is loaded to be counted (D4, MG12).

  `cmd`: `area`, `by` (`:sub_area` or `:tag`, by default what D1 says) and `open` (a group as
  `AreaView`, to draw its claims one by one). Returns `{:ok, overview}`:

    * `area` — `id`, `parent`, `owner`; `by` and `has_sub_areas`;
    * `total` and `open_questions` of the area, as the member sees it;
    * `groups` — at most 12, the largest: `kind`, `id`, `count`, `active`, `suspect`,
      `open_questions` (`nil` for tags) and `one_by_one`; `rest` lists the others;
    * `group_links` — `%{from, to, count}` between two drawn groups, both directions together, only
      above 40 links;
    * `bundles` — one per other area (`to_area`, its highest area outside this one) with the links
      to and from it (`count`) and those of each group (`by_group`, keyed by `{kind, id}`);
      `links_by_group` is false when they could not be told apart by group;
    * `hidden` — the `claims` and `links` the member cannot see, whose areas and tags are not named;
    * `claims` — the strips of the opened group, or of a whole leaf area, when 60 or fewer; else
      `nil`.

  Grouped by tag, an area with sub-areas has neither lines nor the bundles of each group, and so has
  a leaf area over 50 000 claims. An internal link hidden between claims of several tags counts once
  per pair of tags. Read-only, no events, no usage record.
  """
  alias Tejente.Knowledge.Search.Application.AreaView
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_groups 12
  @line_above 40
  @one_by_one 60
  @tag_links_up_to 50_000

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> overview(d, actor_id, cmd) end)

  defp overview(d, actor_id, cmd) do
    view = AreaView.open!(d, actor_id, cmd.area)
    by = by(view, cmd[:by])
    areas = [view.area.id | below(view)]

    by_area = d.claims.count_by_group(d.scope, areas, :area)
    {rows, hidden} = split(d, view, by_area)
    total = count(rows)

    groups = groups(d, view, by, areas, rows)
    {drawn, rest} = Enum.split(groups, @max_groups)
    links = links(d, view, by, areas, count(by_area))

    %{
      area: Map.take(view.area, [:id, :parent, :owner]),
      by: by,
      has_sub_areas: view.children != [],
      total: total,
      open_questions: AreaView.open_questions(d, MapSet.to_list(view.shown)),
      groups: drawn,
      rest: rest,
      group_links: lines(links.internal, drawn),
      links_by_group: links.by_group,
      bundles: bundles(links),
      hidden: %{claims: count(hidden), links: links.hidden},
      claims: claims(d, view, cmd[:open], groups, total)
    }
  end

  defp by(view, :sub_area), do: if(view.children == [], do: :tag, else: :sub_area)
  defp by(view, nil), do: by(view, :sub_area)
  defp by(_view, :tag), do: :tag
  defp by(_view, _), do: Context.fail!(:invalid_input, "by must be sub_area or tag")

  # Every area below the opened one, seen or not: what is hidden is counted, never named.
  defp below(view),
    do:
      for(
        {id, _} <- view.parents,
        id != view.area.id and AreaView.child_of(view, id) != nil,
        do: id
      )

  # The rows the member sees (their area shown, and the claims in it) and the rest.
  defp split(d, view, rows) do
    seen? = AreaView.sees(d, view.actor, rows)
    Enum.split_with(rows, &(&1.area in view.shown and seen?.(&1)))
  end

  # claims in the states the map counts
  defp count(rows), do: Enum.sum_by(rows, &(in_state(&1, :active) + in_state(&1, :suspect)))
  defp in_state(row, state), do: Map.get(row.counts_by_state, state, 0)

  # -- groups ------------------------------------------------------------------

  defp groups(d, view, :sub_area, _areas, rows) do
    by_child = Enum.group_by(rows, &AreaView.child_of(view, &1.area))
    root = view.area.id

    children =
      for child <- view.children do
        {below, _} = AreaView.members_of(view, {:sub_area, child})
        group(:sub_area, child, Map.get(by_child, child, []), AreaView.open_questions(d, below))
      end

    own = Map.get(by_child, root, [])

    own =
      if count(own) > 0,
        do: [group(:own, root, own, AreaView.open_questions(d, [root]))],
        else: []

    sorted(children ++ own)
  end

  defp groups(d, view, :tag, areas, _rows) do
    {rows, _hidden} = split(d, view, d.claims.count_by_group(d.scope, areas, :tag))

    rows
    |> Enum.group_by(& &1.tag)
    |> Enum.map(fn
      {nil, rows} -> group(:untagged, nil, rows, nil)
      {tag, rows} -> group(:tag, tag, rows, nil)
    end)
    |> Enum.reject(&(&1.count == 0))
    |> sorted()
  end

  defp group(kind, id, rows, open_questions) do
    active = Enum.sum_by(rows, &in_state(&1, :active))
    suspect = Enum.sum_by(rows, &in_state(&1, :suspect))

    %{
      kind: kind,
      id: id,
      count: active + suspect,
      active: active,
      suspect: suspect,
      open_questions: open_questions,
      one_by_one: active + suspect <= @one_by_one
    }
  end

  defp sorted(groups), do: Enum.sort_by(groups, &{-&1.count, to_string(&1.id)})

  # -- links -------------------------------------------------------------------

  # `%{internal: [{group, group, count}], boundary: [{to_area, group, count}], totals:
  # [{to_area, count}], hidden}`. `totals` count each link once; `boundary` once per group.
  defp links(d, view, by, areas, held) do
    rows = d.graph.group_link_counts(d.scope, areas, :area)
    links = classify(d, view, rows, &sub_group(view, &1))
    totals = for {to_area, _group, count} <- links.boundary, do: {to_area, count}
    links = Map.merge(links, %{totals: totals, by_group: true})

    cond do
      by == :sub_area ->
        links

      # by tag, only a leaf area that is not too large says which tag each link leaves from
      length(areas) > 1 or held > @tag_links_up_to ->
        %{links | internal: [], boundary: [], by_group: false}

      true ->
        tagged = d.graph.group_link_counts(d.scope, areas, :tag)
        split = classify(d, view, tagged, &tag_group/1)

        # the links that cross the edge of the area are already in `hidden`
        %{
          links
          | internal: split.internal,
            boundary: split.boundary,
            hidden: links.hidden + split.hidden_internal
        }
    end
  end

  defp classify(d, view, rows, group_of) do
    ends = Enum.flat_map(rows, &[ends(&1, :from), ends(&1, :to)])
    seen? = AreaView.sees(d, view.actor, ends)
    named = named(d, view, ends)

    empty = %{internal: [], boundary: [], hidden: 0, hidden_internal: 0}

    Enum.reduce(rows, empty, fn row, out ->
      from = place(view, ends(row, :from), seen?, named)
      to = place(view, ends(row, :to), seen?, named)

      case {from, to} do
        {{:inside, a}, {:inside, b}} ->
          {a, b} = {group_of.(a), group_of.(b)}
          %{out | internal: [{a, b, row.count} | out.internal]}

        {{:inside, a}, {:outside, area}} ->
          %{out | boundary: [{area, group_of.(a), row.count} | out.boundary]}

        {{:outside, area}, {:inside, b}} ->
          %{out | boundary: [{area, group_of.(b), row.count} | out.boundary]}

        _ ->
          internal? = inside?(view, row.from_area) and inside?(view, row.to_area)

          %{
            out
            | hidden: out.hidden + row.count,
              hidden_internal: out.hidden_internal + if(internal?, do: row.count, else: 0)
          }
      end
    end)
  end

  defp ends(row, :from),
    do: %{area: row.from_area, visibility: row.from_visibility, tag: row.from_tag}

  defp ends(row, :to), do: %{area: row.to_area, visibility: row.to_visibility, tag: row.to_tag}

  defp inside?(view, area), do: AreaView.child_of(view, area) != nil

  # the areas outside this one that a link reaches and the member may be told about
  defp named(d, view, ends) do
    ends
    |> Enum.reject(&inside?(view, &1.area))
    |> Enum.map(&folded(view, &1.area))
    |> Enum.uniq()
    |> Enum.filter(&Context.can_see_area?(d, view.actor, &1))
    |> MapSet.new()
  end

  defp place(view, link_end, seen?, named) do
    cond do
      not seen?.(link_end) -> :hidden
      inside?(view, link_end.area) -> place_inside(view, link_end)
      folded(view, link_end.area) in named -> {:outside, folded(view, link_end.area)}
      true -> :hidden
    end
  end

  defp place_inside(view, link_end),
    do: if(link_end.area in view.shown, do: {:inside, link_end}, else: :hidden)

  # The highest area of `area`'s line that does not hold the opened one; an area above the opened
  # one keeps its name.
  defp folded(view, area) do
    holding = view.parents |> line(view.area.id) |> MapSet.new()

    view.parents
    |> line(area)
    |> Enum.reject(&(&1 in holding))
    |> List.last(area)
  end

  # `area` and every area above it, from `area` up
  defp line(_parents, nil), do: []
  defp line(parents, area), do: [area | line(parents, Map.get(parents, area))]

  defp sub_group(view, link_end) do
    case AreaView.child_of(view, link_end.area) do
      id when id == view.area.id -> {:own, id}
      child -> {:sub_area, child}
    end
  end

  defp tag_group(%{tag: nil}), do: {:untagged, nil}
  defp tag_group(%{tag: tag}), do: {:tag, tag}

  defp lines(internal, drawn) do
    drawn = drawn |> Enum.with_index() |> Map.new(fn {g, i} -> {{g.kind, g.id}, i} end)

    internal
    |> Enum.filter(fn {a, b, _} -> a != b and is_map_key(drawn, a) and is_map_key(drawn, b) end)
    # one line per pair, from the group drawn first
    |> Enum.group_by(
      fn {a, b, _} -> Enum.sort_by([a, b], &drawn[&1]) end,
      fn {_, _, count} -> count end
    )
    |> Enum.map(fn {pair, counts} -> {pair, Enum.sum(counts)} end)
    |> Enum.filter(fn {_, count} -> count > @line_above end)
    |> Enum.sort_by(fn {[a, b], _} -> {drawn[a], drawn[b]} end)
    |> Enum.map(fn {[{from_kind, from}, {to_kind, to}], count} ->
      %{from: %{kind: from_kind, id: from}, to: %{kind: to_kind, id: to}, count: count}
    end)
  end

  defp bundles(%{totals: totals, boundary: boundary}) do
    by_group =
      Enum.group_by(boundary, fn {area, _, _} -> area end, fn {_, group, count} ->
        {group, count}
      end)

    totals
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {area, counts} ->
      groups =
        by_group
        |> Map.get(area, [])
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Map.new(fn {group, counts} -> {group, Enum.sum(counts)} end)

      %{to_area: area, count: Enum.sum(counts), by_group: groups}
    end)
    |> Enum.sort_by(&{-&1.count, &1.to_area})
  end

  # -- claim by claim ----------------------------------------------------------

  # an area with sub-areas is drawn as them, however little it holds
  defp claims(d, %{children: []} = view, nil, _groups, total), do: drawn(d, view, nil, total)
  defp claims(_d, _view, nil, _groups, _total), do: nil

  defp claims(d, view, {kind, id} = open, groups, _total) do
    group = Enum.find(groups, &(&1.kind == kind and &1.id == id)) || AreaView.unknown_group!()
    drawn(d, view, open, group.count)
  end

  defp drawn(_d, _view, _group, count) when count > @one_by_one, do: nil

  defp drawn(d, view, group, _count) do
    {areas, tag} = AreaView.members_of(view, group)
    members = d.claims.members(d.scope, areas, tag, AreaView.states())
    ids = members |> Enum.filter(AreaView.sees(d, view.actor, members)) |> Enum.map(& &1.id)

    d.scope |> d.claims.get_many(ids) |> Enum.map(&AreaView.strip/1)
  end
end

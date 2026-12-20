defmodule TejenteWeb.Diagrams.AreasSheet do
  @moduledoc """
  The picture of the map of areas (DG14, ADR-090), from what `list_areas` answers: a tree of areas and
  sub-areas with their owner and their counts. A door (a discoverable area) carries its name and owner and
  nothing else. An area whose parent is not listed starts its own branch: the parent is not named.

  `opts`: `names` (actor id to name), `date` and `max_lines`. When texts have to be cut to one line, the
  descriptions are left out and only the first 90 areas are listed, and the picture says so.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Diagrams.{Canvas, Words}

  # what still fits at its natural size, two lines each
  @compact_rows 90

  def svg(view, opts) do
    compact? = opts.max_lines == 1
    ordered = ordered(view.areas, view[:root])
    shown = if compact?, do: Enum.take(ordered, @compact_rows), else: ordered
    left_out = length(ordered) - length(shown)

    rows = Enum.map(shown, &row(&1, compact?, opts.names))

    meta =
      [
        %{
          text: ngettext("%{count} area", "%{count} areas", length(ordered)),
          style: :body
        },
        view[:root] && %{text: gettext("From %{area}", area: view.root), style: :body},
        %{text: Words.generated(opts.date), style: :sub}
      ]
      |> Enum.filter(& &1)

    Canvas.outline(
      %{
        title: gettext("Map of areas"),
        meta: meta,
        rows: rows,
        empty: gettext("No areas to show"),
        more: more(left_out),
        cut?: compact? and (left_out > 0 or Enum.any?(view.areas, &described?/1)),
        cut_notice: Words.cut_notice()
      },
      opts.max_lines
    )
  end

  defp more(0), do: nil

  defp more(n),
    do: ngettext("%{count} more area is not shown", "%{count} more areas are not shown", n)

  # `{area, parent drawn or nil, depth}`: each area after its parent, siblings by id
  defp ordered(areas, root) do
    ids = MapSet.new(areas, & &1.id)

    parent = fn area ->
      if area.id != root and MapSet.member?(ids, area.parent), do: area.parent
    end

    children = Enum.group_by(Enum.sort_by(areas, & &1.id), parent)
    branch(children, nil, 0)
  end

  defp branch(children, parent, depth) do
    Enum.flat_map(Map.get(children, parent, []), fn area ->
      [{area, parent, depth} | branch(children, area.id, depth + 1)]
    end)
  end

  defp described?(area), do: area[:visibility] != "discoverable" and area[:description] != nil

  defp row({area, parent, depth}, compact?, names) do
    door? = area[:visibility] == "discoverable"

    blocks =
      [
        %{text: area.id, style: :name},
        %{text: gettext("Owner: %{who}", who: Words.owner(area.owner, names)), style: :body},
        !door? && area[:counts] && %{text: counts(area.counts), style: :sub},
        !door? && !compact? && area[:description] && %{text: area.description, style: :sub}
      ]
      |> Enum.filter(& &1)

    %{
      key: area.id,
      parent: parent,
      depth: depth,
      mark: if(door?, do: :closed, else: :open),
      blocks: blocks
    }
  end

  defp counts(counts) do
    [
      ngettext("%{count} active claim", "%{count} active claims", counts.active),
      counts.suspect > 0 &&
        ngettext("%{count} suspect claim", "%{count} suspect claims", counts.suspect),
      ngettext("%{count} open gap", "%{count} open gaps", counts.open_gaps),
      counts[:open_works] &&
        ngettext("%{count} open work", "%{count} open works", counts.open_works)
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end
end

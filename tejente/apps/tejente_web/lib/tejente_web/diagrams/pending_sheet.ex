defmodule TejenteWeb.Diagrams.PendingSheet do
  @moduledoc """
  The picture of what waits for one person and key (DG16, ADR-090), from what `pending` answers with the
  views of its items: grouped by type, what blocks first, in the order of the list.

  `opts`: `names` (actor id to name), `date` and `max_lines`. When texts have to be cut to one line, each
  item takes two lines and its closing call is left out, and the picture says so.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Diagrams.{Canvas, Words}

  def svg(view, opts) do
    compact? = opts.max_lines == 1
    groups = view[:groups] || []
    shown = groups |> Enum.map(&length(&1.items)) |> Enum.sum()
    total = view.totals.total

    rows =
      Enum.flat_map(groups, fn group ->
        [heading_row(group) | Enum.map(group.items, &row(group, &1, compact?, opts.names))]
      end)

    who = Words.name(opts.names, view.who)

    meta = [
      %{
        text:
          [gettext("Waiting for %{name}", name: who), view[:key]]
          |> Enum.filter(& &1)
          |> Enum.join(" · "),
        style: :body
      },
      %{text: ngettext("%{count} item", "%{count} items", total), style: :body},
      %{text: Words.generated(opts.date), style: :sub}
    ]

    Canvas.outline(
      %{
        title: pgettext("pending diagram", "Pending"),
        meta: meta,
        rows: rows,
        empty: gettext("Nothing pending."),
        more: more(total - shown),
        cut?: compact? and shown > 0,
        cut_notice: Words.cut_notice()
      },
      opts.max_lines
    )
  end

  defp more(n) when n > 0,
    do: ngettext("%{count} more item is not shown", "%{count} more items are not shown", n)

  defp more(_), do: nil

  defp group_key(group), do: "group-#{group.type}"

  defp heading_row(group) do
    text = "#{heading(group.type)} (#{length(group.items)})"
    text = [text, urgency(group.urgency)] |> Enum.filter(& &1) |> Enum.join(" · ")

    %{
      key: group_key(group),
      parent: nil,
      depth: 0,
      mark: :group,
      blocks: [%{text: text, style: :heading}]
    }
  end

  defp urgency(:blocks), do: gettext("blocks others")
  defp urgency(:expires), do: gettext("expires")
  defp urgency(_), do: nil

  defp row(group, item, compact?, names) do
    title = title(item.view, names)
    said = if item.view.label != :skill_update, do: item.view[:text]

    # said even when the texts are cut to one line each
    sends =
      item.view[:systems] && %{text: Words.systems(item.view.systems), style: :body}

    words =
      if compact? do
        [%{text: Enum.join(Enum.filter([title, said], & &1), ": "), style: :name}]
      else
        [%{text: title, style: :name}, said && %{text: said, style: :body}]
      end

    closes =
      !compact? && item[:closes_with] &&
        %{
          text:
            gettext("Closes with: %{call}",
              call: "#{item.closes_with.tool} #{item.closes_with.action}"
            ),
          style: :sub
        }

    %{
      key: item.id,
      parent: group_key(group),
      depth: 1,
      mark: :item,
      blocks: Enum.filter(words ++ [sends, facts(item), closes], & &1)
    }
  end

  defp facts(item) do
    text =
      [
        item[:area],
        item[:since] && gettext("since %{date}", date: Words.date(item.since)),
        lapses(item)
      ]
      |> Enum.filter(& &1)
      |> Enum.join(" · ")

    if text != "", do: %{text: text, style: :sub}
  end

  defp lapses(%{expires_at: %DateTime{} = at, view: %{label: :late_work}}),
    do: gettext("due %{date}", date: Words.date(at))

  defp lapses(%{expires_at: %DateTime{} = at}),
    do: gettext("lapses %{date}", date: Words.date(at))

  defp lapses(_item), do: nil

  defp heading(:decision), do: gettext("Decisions")
  defp heading(:handoff), do: gettext("Handoffs")
  defp heading(:expiring), do: gettext("Expiring")
  defp heading(:gap), do: gettext("Unanswered questions")
  defp heading(:work), do: gettext("Works")
  defp heading(:document), do: gettext("Documents")
  defp heading(:skill_update), do: gettext("Outdated skills")
  defp heading(:access), do: gettext("Access requests")
  defp heading(:pointer), do: gettext("Pointers")
  defp heading(:workflow), do: gettext("Workflows")
  defp heading(:case), do: gettext("Stuck cases")
  defp heading(:form), do: gettext("Forms")

  defp title(%{label: :proposal}, _), do: gettext("Proposal")
  defp title(%{label: :change}, _), do: gettext("Change")
  defp title(%{label: :move}, _), do: gettext("Move")
  defp title(%{label: :dispute}, _), do: gettext("Dispute")
  defp title(%{label: :gap}, _), do: gettext("Unanswered question")
  defp title(%{label: :expiring}, _), do: gettext("Expired or about to expire")
  defp title(%{label: :work}, _), do: gettext("Work assigned")
  defp title(%{label: :late_work}, _), do: gettext("Late work")
  defp title(%{label: :document}, _), do: gettext("Document to download")
  defp title(%{label: :pointer_proposal}, _), do: gettext("Pointer proposal")
  defp title(%{label: :pointer_change}, _), do: gettext("Change of pointer instructions")
  defp title(%{label: :pointer_broken}, _), do: gettext("Broken pointer")
  defp title(%{label: :pointer_stale}, _), do: gettext("Pointer not verified in time")
  defp title(%{label: :workflow_proposal}, _), do: gettext("Workflow proposal")
  defp title(%{label: :workflow_change}, _), do: gettext("Change of workflow")
  defp title(%{label: :case_stalled}, _), do: gettext("Stalled case")
  defp title(%{label: :case_stopped}, _), do: gettext("Case stopped without advancing")

  defp title(%{label: :form, count: count}, _),
    do: ngettext("%{count} submission waiting", "%{count} submissions waiting", count)

  defp title(%{label: :handoff, by: by}, names),
    do: gettext("Handoff from %{name}", name: Words.name(names, by))

  defp title(%{label: :reply, by: by}, names),
    do: gettext("Reply from %{name}", name: Words.name(names, by))

  defp title(%{label: :access, by: by, level: :propose, area: area}, names),
    do:
      gettext("%{name} asks to propose in the area %{area}",
        name: Words.name(names, by),
        area: area
      )

  defp title(%{label: :access, by: by, area: area}, names),
    do: gettext("%{name} asks to read the area %{area}", name: Words.name(names, by), area: area)

  defp title(%{label: :skill_update, text: skill, from: from, to: to}, _),
    do:
      gettext("Skill %{name}: %{from} installed, %{to} approved",
        name: skill,
        from: from,
        to: to
      )
end

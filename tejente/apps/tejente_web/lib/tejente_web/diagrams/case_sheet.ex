defmodule TejenteWeb.Diagrams.CaseSheet do
  @moduledoc """
  The picture of a case on the version it follows (DG4, ADR-090, ADR-131), from the view `case-get` answers:
  where it stands, who closed each phase and how long it took, and what hangs from it that the caller sees.
  `opts`: `names` (actor id to name), `date` and `max_lines`. When texts have to be cut, only the last
  visits of a phase and the first attachments are listed, and the picture says how many are left out.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Diagrams.{Canvas, Words}

  @visits 3
  @attachments 20

  def svg(view, opts) do
    phases = view.diagram.phases
    steps = view[:steps] || []
    current = current(view, steps)

    rows =
      Enum.with_index(phases, fn phase, i ->
        here = Enum.filter(steps, &(&1.phase == phase.name))

        %{
          key: phase.name,
          name: phase.name,
          mark: mark(phase.name, current, here),
          blocks:
            Words.phase(phase, i, phases, opts.names) ++
              visits(view, phase.name, here, current, opts)
        }
      end)

    {attached, left_out?} = attachments(view[:attachments] || [], opts.max_lines)
    appendix = gone(view, phases, steps, current, opts) ++ attached

    cut? =
      left_out? or
        (opts.max_lines != nil and
           Enum.any?(Enum.frequencies_by(steps, & &1.phase), fn {_, n} -> n > @visits end))

    meta =
      [
        %{text: Words.header(view.area, view.version, length(phases)), style: :body},
        %{text: gettext("Case of %{workflow}", workflow: view.diagram.name), style: :body}
      ] ++
        states(view, steps) ++
        [
          view[:waits_for] &&
            %{
              text: gettext("Waits for %{who}", who: Words.who(view.waits_for, opts.names)),
              style: :body
            },
          %{text: Words.generated(opts.date), style: :sub}
        ]

    Canvas.draw(
      %{
        title: view.name,
        meta: Enum.reject(meta, &is_nil/1),
        rows: rows,
        edges: Words.edges(phases),
        finish: pgettext("case diagram", "End"),
        appendix: appendix,
        cut?: cut?,
        cut_notice: Words.cut_notice()
      },
      opts.max_lines
    )
  end

  # the steps of phases the version of the case no longer has (WF55), which have no row of their own
  defp gone(view, phases, steps, current, opts) do
    named = MapSet.new(phases, & &1.name)

    case Enum.reject(steps, &MapSet.member?(named, &1.phase)) do
      [] ->
        []

      left ->
        names = left |> Enum.map(& &1.phase) |> Enum.uniq()

        [%{text: gettext("Phases no longer in this version"), style: :heading}] ++
          Enum.flat_map(names, fn name ->
            here = Enum.filter(left, &(&1.phase == name))

            [%{text: name, style: :body} | visits(view, name, here, current, opts)]
          end)
    end
  end

  # the phase somebody is working on: none in a closed case nor in one nobody can move
  defp current(%{state: :open} = view, steps) do
    if !view[:stalled] and match?(%{}, List.last(steps)) and !List.last(steps)[:closed_at],
      do: view.phase
  end

  defp current(_view, _steps), do: nil

  defp mark(name, name, _steps), do: :current
  defp mark(_name, _current, []), do: :idle
  defp mark(_name, _current, _steps), do: :plain

  defp states(%{state: :done}, _steps),
    do: [%{text: gettext("Done"), style: :state, symbol: :check}]

  defp states(%{state: :cancelled} = view, _steps),
    do: [
      %{
        text: gettext("Cancelled: %{reason}", reason: view[:reason] || ""),
        style: :state,
        symbol: :dash
      }
    ]

  defp states(view, steps) do
    stuck =
      cond do
        view[:stalled] ->
          warn(gettext("Stalled: %{reason}", reason: view.stalled.reason))

        match?(%{closed_at: %DateTime{}}, List.last(steps)) ->
          warn(gettext("Stalled: the work of the phase was closed without advancing"))

        true ->
          %{text: gettext("In progress"), style: :progress, symbol: :dot}
      end

    [
      stuck,
      view[:blocked] && warn(gettext("Blocked")),
      view[:delayed] && warn(gettext("Late"))
    ]
    |> Enum.filter(& &1)
  end

  defp warn(text), do: %{text: text, style: :state, symbol: :warn}

  defp visits(view, phase, [], _current, _opts) do
    case view[:stalled] do
      %{phase: ^phase} -> [warn(gettext("Stalled: nobody to do it"))]
      _ -> [%{text: gettext("Not reached"), style: :sub}]
    end
  end

  defp visits(view, phase, steps, current, opts) do
    repeated? = length(steps) > 1
    shown = if opts.max_lines, do: Enum.take(steps, -@visits), else: steps

    earlier =
      case length(steps) - length(shown) do
        0 ->
          []

        n ->
          [
            %{
              text:
                ngettext(
                  "%{count} earlier visit not shown",
                  "%{count} earlier visits not shown",
                  n
                ),
              style: :sub
            }
          ]
      end

    stalled =
      case view[:stalled] do
        %{phase: ^phase} -> [warn(gettext("Stalled: nobody to do it"))]
        _ -> []
      end

    earlier ++
      Enum.flat_map(shown, fn step ->
        open? = phase == current and !step[:closed_at]
        visit(step, repeated?, open?, opts.names)
      end) ++ stalled
  end

  defp visit(step, repeated?, open?, names) do
    what = what(step, open?, names)

    text =
      if repeated?,
        do: gettext("Visit %{n}: %{what}", n: step.visit, what: what),
        else: capitalise(what)

    main = main(text, step, open?)

    [
      main,
      step[:approved_by] &&
        %{
          text: gettext("Approved by %{who}", who: Words.name(names, step.approved_by)),
          style: :sub
        },
      step[:late] && warn(gettext("Late")),
      open? && step[:state] == :blocked && warn(gettext("Blocked"))
    ]
    |> Enum.filter(& &1)
  end

  # the visit itself: a symbol for how it stands besides the words
  defp main(text, _step, true), do: %{text: text, style: :progress, symbol: :dot}
  defp main(text, %{outcome: :done}, _open?), do: %{text: text, style: :state, symbol: :check}
  defp main(text, %{outcome: :blocked}, _open?), do: warn(text)
  defp main(text, _step, _open?), do: %{text: text, style: :state, symbol: :dash}

  defp what(step, true, names),
    do:
      gettext("in progress with %{who}, %{time} so far",
        who: holder(step, names),
        time: Words.duration(step.duration_seconds)
      )

  defp what(step, false, names) do
    who =
      if step[:closed_by], do: Words.name(names, step.closed_by), else: holder(step, names)

    time = Words.duration(step.duration_seconds)

    closed =
      case step[:outcome] do
        :done -> gettext("closed by %{who} after %{time}", who: who, time: time)
        :blocked -> gettext("blocked, closed by %{who} after %{time}", who: who, time: time)
        :rejected -> gettext("rejected by %{who} after %{time}", who: who, time: time)
        :obsolete -> gettext("closed as obsolete by %{who} after %{time}", who: who, time: time)
        _ -> gettext("open with %{who}, %{time}", who: who, time: time)
      end

    case step[:branch] do
      nil -> closed
      branch -> closed <> " · " <> gettext("answer: %{answer}", answer: Words.answer(branch))
    end
  end

  defp holder(%{assignees: [_ | _] = people}, names), do: Words.who(%{people: people}, names)
  defp holder(%{role: role}, names), do: Words.who(%{role: role}, names)
  defp holder(%{system: system}, names), do: Words.who(%{system: system}, names)
  defp holder(_step, names), do: Words.who(%{people: []}, names)

  defp capitalise(text) do
    {first, rest} = String.split_at(text, 1)
    String.upcase(first) <> rest
  end

  defp attachments([], _max_lines), do: {[], false}

  defp attachments(attachments, max_lines) do
    shown = if max_lines, do: Enum.take(attachments, @attachments), else: attachments
    rest = length(attachments) - length(shown)

    lines =
      Enum.map(shown, fn a ->
        title = a[:title] || gettext("title not shown to this key")
        %{text: "#{kind_label(a.type)}: #{title}", style: :body}
      end)

    more =
      if rest > 0,
        do: [%{text: ngettext("and %{count} more", "and %{count} more", rest), style: :sub}],
        else: []

    {[%{text: gettext("Attachments"), style: :heading} | lines ++ more], rest > 0}
  end

  @doc "The word for the type of a thing that hangs from a case, also for the case screen."
  def kind_label(:claim), do: pgettext("attachment", "Claim")
  def kind_label(:document), do: pgettext("attachment", "Document")
  def kind_label(:pointer), do: pgettext("attachment", "Pointer")
  def kind_label(:work), do: pgettext("attachment", "Work")
  def kind_label(:gap), do: pgettext("attachment", "Gap")
  def kind_label(:entity), do: pgettext("attachment", "Entity")
end

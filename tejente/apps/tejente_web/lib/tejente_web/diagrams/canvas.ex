defmodule TejenteWeb.Diagrams.Canvas do
  @moduledoc """
  The SVG of a picture (ADR-090), written by hand with its styles inline, in the style of the examples:
  white, the logo, a large title, a teal divider and thread, numbered circles. It draws what a template
  hands it and knows nothing of workflows or cases; the words it gets are already in the language asked.

  A sheet is `%{title, meta, rows, edges, finish, appendix}`: `meta` and `appendix` are blocks, `rows` are
  `%{name, blocks, mark: :plain | :current | :idle}`, `edges` comes from `Layout.edges/1` with a `labels`
  map for the lines. A block is `%{text, style}` and, for a state, a `symbol`.
  """
  alias TejenteWeb.Diagrams.{Layout, Text}

  @ink "#101418"
  @secondary "#4a5560"
  @teal "#17979a"
  @teal_text "#0f6e72"
  @idle "#c3cad1"

  @logo_file Path.expand("../../../priv/static/images/tejente.svg", __DIR__)
  @external_resource @logo_file
  @logo Regex.run(~r|<g .*</g>|s, File.read!(@logo_file)) |> hd()

  @margin 40
  @thread 88
  @content 130
  @column 640
  @right @content + @column
  @lanes @right + 96
  @lane 16
  @slot 24
  @gap 30
  @radius 17

  # {size, weight, colour, line height}
  @styles %{
    title: {30, 700, @ink, 38},
    name: {19, 700, @ink, 25},
    body: {15, 400, @ink, 22},
    sub: {15, 400, @secondary, 22},
    state: {15, 500, @ink, 22},
    progress: {15, 700, @teal_text, 22},
    heading: {18, 700, @ink, 30},
    notice: {15, 500, @ink, 22}
  }

  @doc "`%{svg, width, height, cut?}`; `max_lines` cuts every text to that many lines, `nil` cuts none."
  def draw(sheet, max_lines \\ nil) do
    width = width(sheet.edges)
    rows = Enum.map(sheet.rows, &measure_row(&1, max_lines))
    appendix = measure(sheet.appendix, width - 2 * @margin, max_lines)
    cut? = sheet[:cut?] == true or appendix.cut? or Enum.any?(rows, & &1.cut?)

    header = header(sheet, width, max_lines, cut?)
    cut? = cut? or header.cut?

    {rows, finish} = place(rows, sheet.edges, header.height + 34)
    bottom = finish + 24

    svg =
      [
        header.svg,
        thread(sheet.edges, rows, finish),
        side(sheet.edges, rows, finish),
        handoffs(sheet.edges, rows),
        Enum.map(rows, &row/1),
        finish(finish, sheet.finish),
        block_lines(appendix, @margin, bottom + 16)
      ]

    height = bottom + if(appendix.height > 0, do: appendix.height + 24, else: 0) + 16

    %{
      svg:
        IO.iodata_to_binary([
          ~s|<svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}" |,
          ~s|viewBox="0 0 #{width} #{height}" font-family="Archivo">|,
          ~s|<rect x="0" y="0" width="#{width}" height="#{height}" fill="#ffffff"/>|,
          svg,
          "</svg>"
        ]),
      width: width,
      height: height,
      cut?: cut?
    }
  end

  # ── sizes ───────────────────────────────────────────────────────────────────

  defp width(%{side: [], handoffs: []}), do: @right + @margin

  defp width(edges),
    do: @lanes + @lane * max(Enum.max([0 | lanes_of(edges)]), 0) + @margin

  # the number of the lanes does not depend on how tall each row turns out
  defp lanes_of(%{side: side}) do
    side |> Enum.map(&{min(&1.from, &1.to) * 2, max(&1.from, &1.to) * 2 + 1}) |> Layout.lanes()
  end

  # the blocks wrapped to `width`: each line with its style and, on the first one, its symbol
  defp measure(blocks, width, max_lines) do
    {lines, cut?} =
      Enum.flat_map_reduce(blocks, false, fn block, cut? ->
        {size, weight, _, _} = @styles[block.style]
        indent = if block[:symbol], do: 20, else: 0
        {lines, cut_here?} = Text.wrap(block.text, width - indent, size, weight, max_lines)

        lines =
          Enum.with_index(lines, fn text, i ->
            %{text: text, style: block.style, symbol: i == 0 && block[:symbol], indent: indent}
          end)

        {lines, cut? or cut_here?}
      end)

    height = lines |> Enum.map(&elem(@styles[&1.style], 3)) |> Enum.sum()
    %{lines: lines, height: height, cut?: cut?}
  end

  defp measure_row(row, max_lines) do
    measured = measure([%{text: row.name, style: :name} | row.blocks], @column - 10, max_lines)
    Map.merge(row, measured)
  end

  defp header(sheet, width, max_lines, cut?) do
    title = measure([%{text: sheet.title, style: :title}], width - 112 - @margin, max_lines)

    notice =
      if (cut? or title.cut?) and sheet[:cut_notice],
        do: [%{text: sheet.cut_notice, style: :notice, symbol: :warn}],
        else: []

    meta = measure(sheet.meta ++ notice, width - 112 - @margin, max_lines)
    height = 30 + title.height + meta.height + 16

    svg = [
      ~s|<svg x="#{@margin}" y="34" width="56" height="42" viewBox="187 236 378 285">#{@logo}</svg>|,
      block_lines(title, 112, 30),
      block_lines(meta, 112, 30 + title.height + 4),
      ~s|<line x1="#{@margin}" y1="#{height}" x2="#{width - @margin}" y2="#{height}" |,
      ~s|stroke="#{@teal}" stroke-width="3"/>|
    ]

    %{svg: svg, height: height, cut?: title.cut? or meta.cut?}
  end

  # where each row goes, and the lines that leave and reach it
  defp place(rows, edges, top) do
    {rows, finish} =
      rows
      |> Enum.with_index()
      |> Enum.map_reduce(top, fn {row, i}, y ->
        slots = slots(edges, i)
        height = Enum.max([row.height, length(slots) * @slot + 4, 44])
        {Map.merge(row, %{index: i, y: y, slots: slots}), y + height + @gap}
      end)

    {rows, finish}
  end

  defp slots(edges, i) do
    out = for e <- edges.side, e.from == i, do: {:out, e}
    handoff = for h <- edges.handoffs, h.from == i, do: {:handoff, h}
    arrive = for e <- edges.side, e.to == i, uniq: true, do: {:in, e.kind}
    out ++ handoff ++ arrive
  end

  defp slot_y(row, key), do: row.y + 12 + Enum.find_index(row.slots, &(&1 == key)) * @slot

  defp centre(row), do: row.y + 14

  # ── lines ───────────────────────────────────────────────────────────────────

  defp thread(edges, rows, finish) do
    rows = List.to_tuple(rows)

    Enum.map(edges.thread, fn edge ->
      from = centre(elem(rows, edge.from)) + @radius

      to =
        if edge.from + 1 < tuple_size(rows),
          do: centre(elem(rows, edge.from + 1)) - @radius,
          else: finish + 14 - 9

      label = Enum.map_join(edge.answers, " / ", &edges.labels[&1])

      [
        ~s|<g data-edge="advance">|,
        ~s|<line x1="#{@thread}" y1="#{from}" x2="#{@thread}" y2="#{to - 6}" stroke="#{@teal}" stroke-width="3"/>|,
        ~s|<path d="M #{@thread} #{to} l -6 -9 l 12 0 z" fill="#{@teal}"/>|,
        text(label, @thread - 10, from + 18, 13, 500, @ink, "end"),
        "</g>"
      ]
    end)
  end

  defp side(%{side: []}, _rows, _finish), do: []

  defp side(edges, rows, finish) do
    rows = List.to_tuple(rows)
    finish_row = %{y: finish, slots: Enum.uniq(for e <- edges.side, do: {:in, e.kind})}

    ends =
      Enum.map(edges.side, fn e ->
        target = if e.to < tuple_size(rows), do: elem(rows, e.to), else: finish_row
        {slot_y(elem(rows, e.from), {:out, e}), slot_y(target, {:in, e.kind})}
      end)

    lanes = ends |> Enum.map(fn {a, b} -> {min(a, b) - 4, max(a, b) + 4} end) |> Layout.lanes()

    [edges.side, ends, lanes]
    |> Enum.zip()
    |> Enum.map(fn {e, {from, to}, lane} ->
      x = @lanes + lane * @lane
      {colour, dash} = line(e.kind)

      label =
        if e.kind == :blocked,
          do: edges.labels.blocked,
          else: Enum.map_join(e.answers, " / ", &edges.labels[&1])

      [
        ~s|<g data-edge="#{e.kind}">|,
        ~s|<path d="M #{@right + 4} #{from} H #{x} V #{to} H #{@right + 12}" fill="none" |,
        ~s|stroke="#{colour}" stroke-width="2"#{dash}/>|,
        ~s|<path d="M #{@right + 4} #{to} l 9 -5 l 0 10 z" fill="#{colour}"/>|,
        text(label, @right + 10, from - 5, 13, 500, @ink, "start"),
        "</g>"
      ]
    end)
  end

  defp line(:blocked), do: {@secondary, ~s| stroke-dasharray="7 5"|}
  defp line(:advance), do: {@teal, ""}

  defp handoffs(edges, rows) do
    Enum.map(edges.handoffs, fn handoff ->
      y = slot_y(Enum.at(rows, handoff.from), {:handoff, handoff})

      [
        ~s|<g data-edge="handoff">|,
        ~s|<path d="M #{@right + 4} #{y} H #{@right + 80}" fill="none" stroke="#{@secondary}" |,
        ~s|stroke-width="2" stroke-dasharray="7 5"/>|,
        ~s|<circle cx="#{@right + 84}" cy="#{y}" r="4" fill="#{@secondary}"/>|,
        text(edges.labels.blocked, @right + 10, y - 5, 13, 500, @ink, "start"),
        "</g>"
      ]
    end)
  end

  # ── rows and words ──────────────────────────────────────────────────────────

  defp row(row) do
    {fill, stroke, colour} =
      case row.mark do
        :current -> {@teal, @teal, "#ffffff"}
        :idle -> {"#ffffff", @idle, @secondary}
        :plain -> {"#ffffff", @teal, @ink}
      end

    current = if row.mark == :current, do: ~s| data-current="#{Text.escape(row.key)}"|, else: ""

    [
      ~s|<g data-phase="#{Text.escape(Text.clean(row.key))}"#{current}>|,
      ~s|<circle cx="#{@thread}" cy="#{centre(row)}" r="#{@radius}" fill="#{fill}" stroke="#{stroke}" |,
      ~s|stroke-width="2.5"/>|,
      text(Integer.to_string(row.index + 1), @thread, centre(row) + 6, 16, 700, colour, "middle"),
      block_lines(row, @content, row.y),
      "</g>"
    ]
  end

  defp finish(y, label) do
    [
      ~s|<circle cx="#{@thread}" cy="#{y + 14}" r="9" fill="#{@ink}"/>|,
      text(label, @content, y + 20, 17, 700, @ink, "start")
    ]
  end

  defp block_lines(%{lines: lines}, x, top) do
    {svg, _} =
      Enum.map_reduce(lines, top, fn line, y ->
        {size, weight, colour, height} = @styles[line.style]
        baseline = y + round(height * 0.75)

        svg = [
          symbol(line.symbol, x, baseline),
          text(line.text, x + line.indent, baseline, size, weight, colour, "start")
        ]

        {svg, y + height}
      end)

    svg
  end

  # a state is a shape and a word; the shapes are drawn, the font has none
  defp symbol(:check, x, y),
    do: stroke("M #{x + 1} #{y - 5} l 4 4 l 8 -9", @teal_text)

  defp symbol(:dot, x, y),
    do: ~s|<circle cx="#{x + 7}" cy="#{y - 5}" r="6" fill="#{@teal_text}"/>|

  defp symbol(:dash, x, y), do: stroke("M #{x + 1} #{y - 5} h 12", @secondary)

  defp symbol(:warn, x, y),
    do: [
      stroke("M #{x + 7} #{y - 13} l 7 13 h -14 z", @ink),
      stroke("M #{x + 7} #{y - 8} v 3 M #{x + 7} #{y - 2.5} v 0.5", @ink)
    ]

  defp symbol(_none, _x, _y), do: []

  defp stroke(d, colour),
    do:
      ~s|<path d="#{d}" fill="none" stroke="#{colour}" stroke-width="2" stroke-linejoin="round"/>|

  defp text("", _x, _y, _size, _weight, _colour, _anchor), do: []

  defp text(words, x, y, size, weight, colour, anchor),
    do: [
      ~s|<text x="#{x}" y="#{y}" font-size="#{size}" font-weight="#{weight}" fill="#{colour}" |,
      ~s|text-anchor="#{anchor}">|,
      Text.escape(Text.clean(words)),
      "</text>"
    ]
end

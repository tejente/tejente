defmodule TejenteWeb.CaseDiagram do
  @moduledoc """
  The phases of the version of a case as a server-rendered SVG (WF32): one box per phase in the order of the
  template, advance arrows on the left (solid, `yes`/`no` where the phase asks) and block arrows on the right
  (dashed). The same facts are listed in words beside it, so nothing is said by the drawing alone.
  """
  use Phoenix.Component
  use Gettext, backend: TejenteWeb.Gettext

  @width 640
  @box_w 220
  @box_h 40
  @gap 80
  @left 210
  @mid 320
  @right 430
  @label 26

  attr :diagram, :map, required: true
  attr :current, :string, default: nil

  def diagram(assigns) do
    assigns = assign(assigns, layout(assigns.diagram.phases))

    ~H"""
    <svg
      id="case-diagram"
      class="cj-diagram"
      viewBox={"0 0 #{@width} #{@height}"}
      width="100%"
      role="img"
      aria-label={gettext("Diagram of the phases of %{name}", name: @diagram.name)}
    >
      <defs>
        <marker
          id="case-arrow"
          viewBox="0 0 10 10"
          refX="9"
          refY="5"
          markerWidth="7"
          markerHeight="7"
          orient="auto-start-reverse"
        >
          <path d="M 0 0 L 10 5 L 0 10 z" />
        </marker>
      </defs>
      <g :for={edge <- @edges} class={["cj-edge", "cj-edge-#{edge.kind}"]} data-edge={edge.kind}>
        <path d={edge.path} marker-end="url(#case-arrow)" />
        <text :if={edge.label} x={edge.x} y={edge.y} text-anchor="middle">{edge.label}</text>
      </g>
      <g
        :for={node <- @nodes}
        class={["cj-node", node.name == @current && "cj-node-current"]}
        data-current={node.name == @current}
      >
        <title>{node.title}</title>
        <rect x={node.x} y={node.y} width={node.w} height={node.h} />
        <text x={node.x + div(node.w, 2)} y={node.y + 25} text-anchor="middle">{node.text}</text>
      </g>
    </svg>
    """
  end

  defp layout(phases) do
    rows = phases |> Enum.with_index() |> Map.new(fn {p, i} -> {p.name, i} end)
    last = length(phases)

    nodes =
      Enum.with_index(phases, fn p, i -> node_at(i, p.name, short(p.name)) end) ++
        [node_at(last, nil, pgettext("case diagram", "End"))]

    edges =
      Enum.flat_map(phases, fn phase ->
        advance(phase, rows, last) ++ blocked(phase, rows)
      end)

    %{nodes: nodes, edges: edges, width: @width, height: last * @gap + @box_h + 20}
  end

  defp node_at(row, name, text),
    do: %{
      name: name || :end,
      title: name || text,
      text: text,
      x: @mid - div(@box_w, 2),
      y: top(row),
      w: @box_w,
      h: @box_h
    }

  defp top(row), do: row * @gap + 10

  defp advance(%{branches: branches} = phase, rows, last) when is_list(branches) do
    Enum.map(branches, fn branch ->
      to = if branch[:to], do: rows[branch[:to]], else: last
      forward(rows[phase.name], to, answer(branch.answer))
    end)
  end

  defp advance(phase, rows, last) do
    to = if phase[:next], do: rows[phase.next], else: last
    [forward(rows[phase.name], to, nil)]
  end

  # to the next row it goes straight down; further, it bends to the left
  defp forward(from, to, label) when to == from + 1 do
    y = top(from) + @box_h

    %{
      kind: "advance",
      path: "M #{@mid} #{y} L #{@mid} #{top(to)}",
      label: label,
      x: @mid + @label,
      y: y + 24
    }
  end

  defp forward(from, to, label), do: bend("advance", from, to, label, @left, -1)

  defp blocked(phase, rows) do
    case phase do
      %{blocked_exit: exit} when is_binary(exit) ->
        [bend("blocked", rows[phase.name], rows[exit], nil, @right, 1)]

      _ ->
        []
    end
  end

  defp bend(kind, from, to, label, x, side) do
    y1 = top(from) + div(@box_h, 2)
    y2 = top(to) + div(@box_h, 2) - side * 8
    far = x + side * (40 + abs(to - from) * 30)

    %{
      kind: kind,
      path: "M #{x} #{y1} C #{far} #{y1}, #{far} #{y2}, #{x} #{y2}",
      label: label,
      x: x + side * @label,
      y: y1 - 6
    }
  end

  defp short(name),
    do: if(String.length(name) > 24, do: String.slice(name, 0, 23) <> "…", else: name)

  @doc "A yes/no answer in words."
  def answer("yes"), do: pgettext("branch answer", "yes")
  def answer("no"), do: pgettext("branch answer", "no")
end

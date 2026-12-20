defmodule TejenteWeb.Diagrams.WorkflowSheet do
  @moduledoc """
  The picture of the approved version of a workflow (DG3, ADR-090), from the view `workflow get` answers.
  `opts`: `names` (actor id to name), `date` and `max_lines`.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Diagrams.{Canvas, Words}

  def svg(view, opts) do
    phases = view.phases

    rows =
      Enum.with_index(phases, fn phase, i ->
        %{
          key: phase.name,
          name: phase.name,
          mark: :plain,
          blocks: Words.phase(phase, i, phases, opts.names)
        }
      end)

    meta =
      [
        %{text: Words.header(view.area, view.version, length(phases)), style: :body},
        view[:description] && %{text: view.description, style: :sub},
        %{text: Words.generated(opts.date), style: :sub}
      ]
      |> Enum.reject(&is_nil/1)

    Canvas.draw(
      %{
        title: view.name,
        meta: meta,
        rows: rows,
        edges: Words.edges(phases),
        finish: pgettext("case diagram", "End"),
        appendix: [],
        cut_notice: Words.cut_notice()
      },
      opts.max_lines
    )
  end
end

defmodule TejenteWeb.MenuTiles do
  @moduledoc "The tiles of the grid menus: of a network (UX3) and of the instance (WB20)."
  use TejenteWeb, :html

  @doc "One tile: the link `tile-<id>` with the icon of its id, a name, a sentence and, above zero, a count."
  attr :id, :string, required: true
  attr :path, :string, required: true
  attr :label, :string, required: true
  attr :text, :string, required: true
  attr :count, :integer, default: 0
  attr :warning, :any, default: nil

  # WB22: `{kind, text}`, a mark at the foot of the tile. `:warn` and `:bad` also colour its bottom edge
  attr :note, :any, default: nil
  # a note of words too long for the side of a narrow tile goes under the text
  attr :note_under, :boolean, default: false

  def tile(assigns) do
    ~H"""
    <.link
      id={"tile-" <> @id}
      class={["cj-menu-tile", edge(@note)]}
      navigate={@path}
    >
      <span class="cj-menu-icon"><.icon name={@id} /></span>
      <span class="cj-menu-body">
        <span class="cj-menu-name">
          {@label} <span :if={@count > 0} class="cj-count">{@count}</span>
        </span>
        <span class="cj-menu-text">{@text}</span>
        <span :if={@warning} class="cj-menu-warning">! {@warning}</span>
        <.note :if={@note && @note_under} note={@note} />
      </span>
      <.note :if={@note && !@note_under} note={@note} />
    </.link>
    """
  end

  defp edge({kind, _}) when kind in [:warn, :bad], do: "cj-tile-#{kind}"
  defp edge(_note), do: nil

  attr :note, :any, required: true

  # the state is said with a symbol and words, never with the colour alone
  defp note(assigns) do
    {kind, text} = assigns.note
    assigns = assign(assigns, kind: kind, text: text, symbol: symbol(kind))

    ~H"""
    <span class={["cj-note", "cj-note-#{@kind}"]}>
      <span :if={@symbol}>{@symbol}</span> {@text}
    </span>
    """
  end

  defp symbol(:ok), do: "✓"
  defp symbol(:warn), do: "!"
  defp symbol(:bad), do: "×"
  defp symbol(:none), do: nil

  # 24×24 line drawings; the tile's text is its name, so they say nothing to a screen reader.
  @icons %{
    "today" => "M4 6h16v14H4z M4 10h16 M8 3v4 M16 3v4",
    "decide" => "M4 4h16v16H4z M8 12l3 3 5-6",
    "connect" => "M9 3v6 M15 3v6 M6 9h12v3a6 6 0 0 1-12 0z M12 18v3",
    "activity" => "M3 12h4l3-7 4 14 3-7h4",
    "claims" => "M5 4h14v16H5z M9 9h6 M9 13h6 M9 17h3",
    "documents" => "M6 3h8l4 4v14H6z M14 3v4h4",
    "work" => "M3 8h18v12H3z M9 8V4h6v4 M3 13h18",
    "cases" => "M3 6h7l2 2h9v11H3z",
    "skills" => "M12 3l2.5 6 6.5.5-5 4 1.5 6.5-5.5-3.5-5.5 3.5L8 13.5l-5-4 6.5-.5z",
    "entities" => "M9 5a3 3 0 1 0 0 6a3 3 0 0 0 0-6z M3 20v-2a5 5 0 0 1 12 0v2 M16 8h5 M16 12h5",
    "pointers" => "M7 17L17 7 M9 7h8v8 M5 5v14h14",
    "secrets" => "M5 11h14v10H5z M8 11V7a4 4 0 0 1 8 0v4",
    "forms" => "M5 3h14v18H5z M8 8h8 M8 12h8 M8 16h4",
    "contribute" => "M4 4h16v16H4z M12 8v8 M8 12h8",
    "networks" => "M4 4h4v4H4z M16 4h4v4h-4z M10 16h4v4h-4z M8 6h8 M7 8l4 8 M17 8l-4 8",
    "ai-costs" => "M4 20V10 M10 20V4 M16 20v-7 M2 20h20",
    "outbox" => "M3 7h13l-3-3 M21 17H8l3 3",
    "export" => "M12 4v11 M7 11l5 5 5-5 M4 20h16",
    "ai" => "M12 3v4 M12 17v4 M3 12h4 M17 12h4 M8 8h8v8H8z",
    "email" => "M3 5h18v14H3z M3 6l9 7 9-7",
    "systems" => "M3 4h18v6H3z M3 14h18v6H3z M7 7h.5 M7 17h.5",
    "registration" =>
      "M10 4a4 4 0 1 0 0 8a4 4 0 0 0 0-8z M3 21v-2a7 7 0 0 1 11-5.7 M18 14v7 M14.5 17.5h7",
    "legal" => "M6 3h9l4 4v14H6z M14 3v5h5 M9 13h7 M9 17h7",
    "general" => "M4 6h16 M4 12h16 M4 18h10",
    "admin" => "M4 6h16 M4 12h16 M4 18h16 M9 4v4 M15 10v4 M8 16v4",
    "system" => "M12 3l8 3v6c0 4.5-3.4 8-8 9-4.6-1-8-4.5-8-9V6z M8.5 12l2.5 2.5 4.5-5",
    "settings" =>
      "M12 8a4 4 0 1 0 0 8a4 4 0 0 0 0-8z M12 2v4 M12 18v4 M2 12h4 M18 12h4 M5 5l3 3 M16 16l3 3 M19 5l-3 3 M8 16l-3 3"
  }

  attr :name, :string, required: true

  defp icon(assigns) do
    assigns = assign(assigns, path: Map.fetch!(@icons, assigns.name))

    ~H"""
    <svg
      width="28"
      height="28"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      stroke-width="1.8"
      aria-hidden="true"
      focusable="false"
    >
      <path d={@path} />
    </svg>
    """
  end
end

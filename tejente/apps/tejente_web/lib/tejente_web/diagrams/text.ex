defmodule TejenteWeb.Diagrams.Text do
  @moduledoc """
  The words of a picture (ADR-090): what people typed is cleaned of the characters XML does not allow,
  escaped, and wrapped here, because SVG does not wrap. Widths come from the fonts that draw.
  """
  alias TejenteWeb.Diagrams.Font

  # a little room, so a line measured here never ends past its column
  @margin 1.02

  @doc "Valid UTF-8 with no character XML refuses; runs of blanks and line breaks become one space."
  @spec clean(String.t()) :: String.t()
  def clean(text) do
    text
    |> String.replace_invalid("")
    |> String.replace(~r/[\x{0}-\x{8}\x{B}\x{C}\x{E}-\x{1F}\x{FFFE}\x{FFFF}]/u, "")
    |> String.replace(~r/\s+/u, " ")
  end

  @doc "`text` as it goes inside an element or an attribute: markup in it is only text."
  @spec escape(String.t()) :: String.t()
  def escape(text), do: Plug.HTML.html_escape(text)

  @doc "How wide `text` is drawn at `size` and `weight` (400, 500 or 700)."
  @spec width(String.t(), number(), 400 | 500 | 700) :: float()
  def width(text, size, weight) do
    advances = Font.advances(weight)

    text
    |> String.to_charlist()
    |> Enum.reduce(0, &(Font.advance(advances, &1) + &2))
    |> Kernel.*(size * @margin / advances.units)
  end

  @doc """
  `{lines, cut?}`: `text` cleaned and wrapped to `max` wide. A word longer than a line is broken. With
  `max_lines`, what does not fit is cut and the last line ends in an ellipsis.
  """
  @spec wrap(String.t(), number(), number(), 400 | 500 | 700, pos_integer() | nil) ::
          {[String.t()], boolean()}
  def wrap(text, max, size, weight, max_lines \\ nil) do
    fits? = &(width(&1, size, weight) <= max)

    lines =
      text
      |> clean()
      |> String.split(" ", trim: true)
      |> Enum.flat_map(&pieces(&1, fits?))
      |> Enum.reduce([], fn {word, joins?}, lines -> place(lines, word, joins?, fits?) end)
      |> Enum.reverse()

    cut(lines, max_lines, fits?)
  end

  # a word, or the pieces of one too long for a line; only the first piece takes a space before it
  defp pieces(word, fits?) do
    if fits?.(word) do
      [{word, false}]
    else
      [first | rest] =
        word
        |> String.graphemes()
        |> Enum.reduce([""], &add(&1, &2, fits?))
        |> Enum.reverse()

      [{first, false} | Enum.map(rest, &{&1, true})]
    end
  end

  defp add(char, [line | done], fits?) do
    if line == "" or fits?.(line <> char),
      do: [line <> char | done],
      else: [char, line | done]
  end

  defp place([], word, _joins?, _fits?), do: [word]
  defp place(lines, word, true, _fits?), do: [word | lines]

  defp place([line | done], word, false, fits?) do
    longer = line <> " " <> word
    if fits?.(longer), do: [longer | done], else: [word, line | done]
  end

  defp cut(lines, nil, _fits?), do: {lines, false}

  defp cut(lines, max_lines, _fits?) when length(lines) <= max_lines, do: {lines, false}

  defp cut(lines, max_lines, fits?) do
    {kept, [last]} = lines |> Enum.take(max_lines) |> Enum.split(-1)
    {kept ++ [ellipsis(last, fits?)], true}
  end

  defp ellipsis(line, fits?) do
    if fits?.(line <> "…") or line == "",
      do: line <> "…",
      else: ellipsis(String.slice(line, 0..-2//1), fits?)
  end
end

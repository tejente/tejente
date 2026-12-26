defmodule TejenteWeb.Diagrams.Font do
  @moduledoc """
  The Archivo faces of the pictures (ADR-090), committed under `priv/diagrams/fonts` with their licence.
  It reads from the TrueType files how wide each character is, to wrap the text, and builds once the font
  database that `resvg` draws with. System fonts are never read, so a picture is the same everywhere.
  """

  @files %{400 => "Archivo-Regular.ttf", 500 => "Archivo-Medium.ttf", 700 => "Archivo-Bold.ttf"}

  @doc "The options of the font database."
  def options do
    [
      font_files: Enum.map(Map.values(@files), &path/1),
      skip_system_fonts: true,
      serif_family: "Archivo",
      sans_serif_family: "Archivo",
      monospace_family: "Archivo"
    ]
  end

  @doc "The font database, built on first use and reused."
  def database, do: cached({__MODULE__, :database}, &build/0)

  @doc "The advance widths of a weight: `%{units, missing, widths}`."
  def advances(weight),
    do: cached({__MODULE__, weight}, fn -> read(File.read!(path(Map.fetch!(@files, weight)))) end)

  @doc false
  def advance(%{widths: widths, missing: missing}, char), do: Map.get(widths, char, missing)

  defp path(file), do: Application.app_dir(:tejente_web, "priv/diagrams/fonts/" <> file)

  defp cached(key, build) do
    case :persistent_term.get(key, nil) do
      nil ->
        value = build.()
        :persistent_term.put(key, value)
        value

      value ->
        value
    end
  end

  defp build do
    {:ok, database} = Resvg.init_fontdb(options())
    database
  end

  # head (units per em), hhea and hmtx (widths by glyph), cmap format 4 (glyph by character)
  defp read(<<_::32, count::16, _::48, records::binary-size(count * 16), _::binary>> = font) do
    tables =
      for <<tag::binary-size(4), _::32, offset::32, length::32 <- records>>,
        into: %{},
        do: {tag, binary_part(font, offset, length)}

    <<_::binary-size(18), units::16, _::binary>> = tables["head"]
    <<_::binary-size(34), metrics::16, _::binary>> = tables["hhea"]

    by_glyph =
      for <<advance::16, _::16 <- binary_part(tables["hmtx"], 0, metrics * 4)>>, do: advance

    by_glyph = List.to_tuple(by_glyph)
    width = fn glyph -> elem(by_glyph, min(glyph, tuple_size(by_glyph) - 1)) end

    widths =
      for {char, glyph} <- glyphs(tables["cmap"]),
          glyph != 0,
          into: %{},
          do: {char, width.(glyph)}

    %{units: units, missing: width.(0), widths: widths}
  end

  defp glyphs(<<_::16, count::16, records::binary-size(count * 8), _::binary>> = cmap) do
    offset =
      Enum.find_value(for(<<p::16, e::16, o::32 <- records>>, do: {p, e, o}), fn
        {3, 1, offset} -> offset
        _ -> nil
      end)

    <<_::binary-size(^offset), 4::16, length::16, _::binary>> = cmap
    format4(binary_part(cmap, offset, length))
  end

  defp format4(<<_::48, doubled::16, _::48, rest::binary>> = table) do
    <<ends::binary-size(^doubled), _::16, starts::binary-size(^doubled),
      deltas::binary-size(^doubled), ranges::binary-size(^doubled), _::binary>> = rest

    words = fn binary -> for <<word::16 <- binary>>, do: word end
    # where the range offsets start in the table, which they are relative to
    at = 16 + 3 * doubled

    [words.(ends), words.(starts), words.(deltas), words.(ranges)]
    |> Enum.zip()
    |> Enum.with_index()
    |> Enum.flat_map(fn {{last, first, delta, range}, segment} ->
      for char <- first..last, char < 0xFFFF do
        {char, glyph(table, at + 2 * segment, char - first, char, delta, range)}
      end
    end)
  end

  defp glyph(_table, _at, _nth, char, delta, 0), do: rem(char + delta, 0x10000)

  defp glyph(table, at, nth, _char, delta, range) do
    offset = at + range + 2 * nth
    <<_::binary-size(^offset), glyph::16, _::binary>> = table
    if glyph == 0, do: 0, else: rem(glyph + delta, 0x10000)
  end
end

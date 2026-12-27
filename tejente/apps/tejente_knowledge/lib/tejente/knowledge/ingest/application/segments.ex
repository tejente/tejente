defmodule Tejente.Knowledge.Ingest.Application.Segments do
  @moduledoc """
  The text of a document cut into the segments the model reads (IN1, EV10).
  """
  alias Tejente.Knowledge.Shared.Application.Context

  @doc """
  Sections split at paragraph boundaries, each piece at most `max` characters. When the reader gives
  pages, consecutive short pages share a piece, and each piece says which text is of which page in
  `parts` (EV10, ADR-098).
  """
  def segment(sections, max) do
    if Enum.any?(sections, & &1[:page]),
      do: segment_pages(sections, max),
      else: Enum.flat_map(sections, &segment_section(&1, max, fn p -> pieces(p, max) end))
  end

  # A page is cut as a section is, but never inside a word, so that an excerpt that runs from one
  # piece into the next is still found. Then the pages are put together up to `max`; a part with a
  # title of its own starts a new piece unless it is the title the piece already has.
  defp segment_pages(sections, max) do
    sections
    |> Enum.flat_map(fn s ->
      s
      |> segment_section(max, &word_pieces(&1, max))
      |> Enum.map(&{&1[:title], %{page: s[:page], text: &1.text}})
    end)
    |> Enum.reduce([], &pack(&1, &2, max))
    |> Enum.reverse()
  end

  defp pack({title, part}, [current | done], max) do
    if (title == nil or title == current[:title]) and
         String.length(current.text) + String.length(part.text) + 2 <= max do
      joined = %{
        current
        | text: current.text <> "\n\n" <> part.text,
          parts: current.parts ++ [part]
      }

      [joined | done]
    else
      [packed(title, part), current | done]
    end
  end

  defp pack({title, part}, [], _max), do: [packed(title, part)]

  defp packed(title, part),
    do: Context.compact(%{title: title, text: part.text, parts: [part]})

  # Linear in the size of the text: the length of the segment being filled is kept, not measured again
  # for every paragraph, and the segments are collected backwards.
  defp segment_section(s, max, cut) do
    {out, current, _length} =
      s.text
      |> String.split(~r/\n\s*\n/)
      |> Enum.flat_map(cut)
      |> Enum.reduce({[], "", 0}, &add_piece(&1, &2, s, max))

    out |> push(current, s) |> Enum.reverse()
  end

  defp add_piece(piece, {out, current, length}, s, max) do
    added = String.length(piece)

    cond do
      current == "" ->
        {out, piece, added}

      length + added + 2 > max ->
        {push(out, current, s), piece, added}

      true ->
        # a "\r" left at the end makes one character with the "\n" after it
        separator = if String.ends_with?(current, "\r"), do: 1, else: 2
        {out, current <> "\n\n" <> piece, length + separator + added}
    end
  end

  defp pieces("", _max), do: []

  defp pieces(para, max),
    do: para |> String.graphemes() |> Enum.chunk_every(max) |> Enum.map(&Enum.join/1)

  defp word_pieces("", _max), do: []

  defp word_pieces(text, max) do
    case split_at_start(text, max, max * 8) do
      {all, ""} ->
        [all]

      {head, tail} ->
        piece = cut_at_word(head, tail)
        # what follows the piece is taken from the text, never copied: `piece` starts it
        taken = byte_size(piece)
        rest = binary_part(text, taken, byte_size(text) - taken)
        [String.trim_trailing(piece) | word_pieces(String.trim_leading(rest), max)]
    end
  end

  # `String.split_at/2` costs as much as what it is given, however early it cuts: it is shown the start of
  # the text only, more of it while the characters there are long.
  defp split_at_start(text, max, bytes) when byte_size(text) <= bytes,
    do: String.split_at(text, max)

  defp split_at_start(text, max, bytes) do
    {head, rest} = String.split_at(binary_part(text, 0, whole_chars(text, bytes)), max)

    # near the end of what was shown the last character could be cut short
    if byte_size(rest) > 64 do
      taken = byte_size(head)
      {head, binary_part(text, taken, byte_size(text) - taken)}
    else
      split_at_start(text, max, bytes * 2)
    end
  end

  # The most bytes up to `bytes` that end between two code points.
  defp whole_chars(text, bytes) do
    if :binary.at(text, bytes) in 0x80..0xBF, do: whole_chars(text, bytes - 1), else: bytes
  end

  # The piece of a text split at the limit into `head` and `tail`: a word the limit falls in is left for
  # the rest, unless the piece is that single word.
  def cut_at_word(head, tail) do
    with false <- starts_blank?(tail) or Regex.match?(~r/\s\z/u, head),
         [_, piece, _word] <- Regex.run(~r/\A(.*\s)(\S*)\z/us, head),
         false <- String.trim(piece) == "" do
      piece
    else
      _ -> head
    end
  end

  # Only the first character is shown to the pattern: a Unicode pattern checks the whole of what it is
  # given, and the rest of a long text is long.
  defp starts_blank?(<<first::utf8, _::binary>>), do: Regex.match?(~r/\A\s/u, <<first::utf8>>)
  defp starts_blank?(_tail), do: false

  defp push(out, current, s) do
    case String.trim(current) do
      "" -> out
      text -> [Context.compact(%{title: s[:title], text: text}) | out]
    end
  end
end

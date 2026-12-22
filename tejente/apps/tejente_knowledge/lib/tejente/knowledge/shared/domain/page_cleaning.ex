defmodule Tejente.Knowledge.Shared.Domain.PageCleaning do
  @moduledoc """
  What is done to the text of the pages of a file before it is cut (ADR-099). Pure; the list it gets and
  the one it answers have one string per page, `""` for a page with no text.

  * **Headers and footers.** In a file with three pages with text or more, the first and the last line of
    a page are candidates, and no other line. A candidate goes when the same line, ignoring runs of
    spaces, is at that edge of more than half of those pages and of at least three. A page number
    (`7`, `- 7 -`, `7 / 20`, `page 7 of 20`, `página 7`, or a number set apart at either end of the
    line) is compared by how far it is from the position of the page, which must be the same.
  * **Hyphens.** A line ending in `letters-` is joined with the first word of the next line when that word
    begins in lower case. The hyphen stays when the first part already has one, when the file writes the
    whole word with a hyphen somewhere else in a line, and before a conjunction (`pre- and post-war`);
    otherwise it goes. A word cut by a soft hyphen (U+00AD) is always joined.

  It runs in the server, on text a stranger may have made to be slow: every step is linear in the size of
  the text. Patterns that can backtrack only see bounded pieces, so a line of more than #{500} characters is
  never a header or footer, and a word of more than about #{100} is not taken as a compound or a cut word.
  Only the first #{100_000} lines ending in a hyphen, and as many with one inside, are looked at.
  """

  @conjunctions ~w(and or nor y o e u und oder et ou)
  @soft "\u00AD"
  @line_chars 500
  # bytes of the end of a line looked at for the word a hyphen cuts, and of a word of the file
  @word_bytes 200
  # a line that grows by joining words is left there
  @joined_bytes 2000
  # lines ending in a hyphen looked at in a file: far more than a book of the page limit has
  @max_cuts 100_000

  @spec clean([String.t()]) :: [String.t()]
  def clean(pages) do
    pages = pages |> Enum.map(&lines/1) |> strip_furniture()
    compounds = compounds(pages)

    pages
    |> Enum.map_reduce(@max_cuts, fn page, left ->
      {page, left} = join_hyphens(page, compounds, left, [])
      {page |> Enum.join("\n") |> tidy(), left}
    end)
    |> elem(0)
  end

  defp lines(page) do
    page
    |> String.replace(~r/[\x00-\x08\x0B-\x1F\x7F]/u, "")
    |> String.split("\n")
    |> Enum.map(&(&1 |> String.trim_trailing() |> soft_only_at_end()))
  end

  # Only the one that cuts a word at the end of a line says something.
  defp soft_only_at_end(line) do
    case {String.ends_with?(line, @soft), String.replace(line, @soft, "")} do
      {true, ""} -> ""
      {true, bare} -> bare <> @soft
      {false, bare} -> bare
    end
  end

  defp tidy(text) do
    text
    |> String.replace(@soft, "")
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> String.trim("\n")
    |> blank_to_empty()
  end

  defp blank_to_empty(text), do: if(String.trim(text) == "", do: "", else: text)

  # ── headers and footers ──────────────────────────────────────────────────────────────────────

  defp strip_furniture(pages) do
    with_text = Enum.count(pages, fn page -> Enum.any?(page, &(&1 != "")) end)

    if with_text < 3 do
      pages
    else
      needed = max(div(with_text, 2) + 1, 3)
      # both edges are looked at before anything is removed
      found = for edge <- [:first, :last], do: repeated(pages, edge, needed)

      for {page, number} <- Enum.with_index(pages, 1), do: drop_edges(page, number, found)
    end
  end

  defp drop_edges(page, number, found) do
    drop = for by_page <- found, index = by_page[number], into: MapSet.new(), do: index
    for {line, index} <- Enum.with_index(page), index not in drop, do: line
  end

  # `%{page number => index of the line to drop}` for one edge.
  defp repeated(pages, edge, needed) do
    candidates =
      for {page, number} <- Enum.with_index(pages, 1),
          index = edge_index(page, edge),
          line = Enum.at(page, index),
          short?(line),
          do: {key(String.replace(line, @soft, ""), number), number, index}

    candidates
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.filter(fn {_key, found} -> length(found) >= needed end)
    |> Enum.flat_map(fn {_key, found} -> for {_, number, index} <- found, do: {number, index} end)
    |> Map.new()
  end

  defp edge_index(page, :first), do: Enum.find_index(page, &(&1 != ""))

  defp edge_index(page, :last) do
    case page |> Enum.reverse() |> Enum.find_index(&(&1 != "")) do
      nil -> nil
      from_end -> length(page) - 1 - from_end
    end
  end

  defp short?(line), do: byte_size(line) <= 4 * @line_chars and String.length(line) <= @line_chars

  @page_number [
    # the whole line: 7, - 7 -, 7 / 20, 7 of 20
    ~r/\A()\s*[-–—]?\s*(\d{1,4})\s*[-–—]?((?:\s*(?:\/|of|de|von)\s*\d{1,4})?)\s*\z/iu,
    # a word for page: page 7 of 20, pág. 7
    ~r/\A(.*?\b(?:page|pág\.?|página|p\.|seite)\s*)(\d{1,4})\b(.*)\z/iu,
    # set apart at the end or at the start of the line
    ~r/\A(.*(?:\s{2,}|\|\s*))(\d{1,4})()\s*\z/u,
    ~r/\A(\s*)(\d{1,4})((?:\s{2,}|\s*\|).*)\z/u
  ]

  defp key(line, position) do
    case Enum.find_value(@page_number, &Regex.run(&1, line)) do
      [_, before, number, rest] ->
        rest = String.replace(rest, ~r/\A\s*(\/|of|de|von)\s*\d{1,4}/iu, "\\1 #")
        {:numbered, squeeze(before), squeeze(rest), String.to_integer(number) - position}

      nil ->
        {:plain, squeeze(line)}
    end
  end

  defp squeeze(line), do: line |> String.replace(~r/\s+/u, " ") |> String.trim()

  # ── hyphens ──────────────────────────────────────────────────────────────────────────────────

  # The words written with a hyphen inside a line, of the first such lines of the file.
  defp compounds(pages) do
    # compiled once: it is looked for in every line of the file
    hyphens = :binary.compile_pattern(["-", "‐"])

    lines =
      pages
      |> Stream.concat()
      |> Stream.filter(&inner_hyphen?(&1, hyphens))
      |> Stream.take(@max_cuts)

    for line <- lines,
        token <- words(String.replace(line, @soft, "")),
        byte_size(token) <= @word_bytes,
        word = String.replace(token, ~r/\A[-‐]/u, ""),
        Regex.match?(~r/\A\p{L}+(?:[-‐]\p{L}+)+\z/u, word),
        into: MapSet.new(),
        do: normalize(word)
  end

  # A hyphen before the last byte: one that only ends the line is inside no word.
  defp inner_hyphen?("", _hyphens), do: false

  defp inner_hyphen?(line, hyphens),
    do: :binary.match(line, hyphens, scope: {0, byte_size(line) - 1}) != :nomatch

  # Runs of letters and single hyphens.
  defp words(line), do: String.split(line, ~r/[^\p{L}\-‐]+|[-‐]{2,}/u, trim: true)

  defp normalize(word), do: word |> String.downcase() |> String.replace("‐", "-")

  # `{lines, cuts still to look at}`; `done` has the lines behind, last first.
  defp join_hyphens([], _compounds, left, done), do: {Enum.reverse(done), left}

  defp join_hyphens(lines, _compounds, 0, done), do: {Enum.reverse(done, lines), 0}

  defp join_hyphens([line | rest], compounds, left, done) do
    case cut_word(line) do
      nil -> join_hyphens(rest, compounds, left, [line | done])
      cut -> join_next(cut, line, rest, compounds, left - 1, done)
    end
  end

  defp join_next({kind, before, first}, line, rest, compounds, left, done) do
    with {blank, [next | tail]} when length(blank) <= 1 <- Enum.split_while(rest, &(&1 == "")),
         {indent, second, after_word} <- opening_word(next, kind) do
      # what the word was followed by (a comma, a full stop) goes with it
      {punctuation, remainder} = punctuation(after_word)
      word = join(kind, first, second, compounds)
      joined = before <> word <> punctuation

      cond do
        remainder != "" ->
          lines = blank ++ [indent <> remainder | tail]
          join_hyphens(lines, compounds, left, [joined | done])

        byte_size(joined) <= @joined_bytes ->
          cut = known_cut(kind, {before, first, second}, word, punctuation)
          go_on(cut, joined, tail, compounds, left, done)

        true ->
          join_hyphens(tail, compounds, left, [joined | done])
      end
    else
      _ -> join_hyphens(rest, compounds, left, [line | done])
    end
  end

  # A joined line is looked at again. When its cut word is already known it is not read again, so a file of
  # short cut lines costs what its lines do, not what the lines they grow into do.
  defp go_on(nil, line, rest, compounds, left, done),
    do: join_hyphens([line | rest], compounds, left, done)

  defp go_on(_cut, line, rest, _compounds, 0, done),
    do: {Enum.reverse(done, [line | rest]), 0}

  defp go_on(cut, line, rest, compounds, left, done),
    do: join_next(cut, line, rest, compounds, left - 1, done)

  # What `cut_word/1` would say of the joined line, only where it is certain: two halves put together, a
  # hyphen right after them, and a line short enough to be looked at whole. `nil` when it has to be read.
  defp known_cut(:hard, {before, first, second}, word, hyphen)
       when hyphen in ["-", "‐"] and byte_size(word) == byte_size(first) + byte_size(second) and
              byte_size(before) + byte_size(word) <= @word_bytes,
       do: {:hard, before, word}

  defp known_cut(_kind, _halves, _word, _punctuation), do: nil

  # `{what sticks to the word, the rest of the line}`.
  defp punctuation(after_word) when after_word in ["", "-"], do: {after_word, ""}

  defp punctuation(after_word) do
    [_, punctuation, remainder] = Regex.run(~r/\A([^\s]*)\s*(.*)\z/us, after_word)
    {punctuation, remainder}
  end

  # The line without the hyphen it ends with: `{kind, what comes before the cut word, the cut word}`.
  # A soft hyphen needs no word: the two halves are just put together.
  defp cut_word(line) do
    cond do
      String.ends_with?(line, @soft) ->
        {:soft, String.replace_suffix(line, @soft, ""), ""}

      String.ends_with?(line, "-") ->
        hard_cut(binary_part(line, 0, byte_size(line) - 1))

      String.ends_with?(line, "‐") ->
        hard_cut(binary_part(line, 0, byte_size(line) - byte_size("‐")))

      true ->
        nil
    end
  end

  defp hard_cut(body) do
    {tail, whole?} = ending(body)
    token = tail |> words_with_marks() |> List.last("")
    word = String.replace(token, ~r/\A[-‐\p{M}]+/u, "")

    # a word that fills the end looked at may be longer than it: left as it is
    if (whole? or token != tail) and
         Regex.match?(~r/\A(?:\p{L}+[-‐])*\p{L}[\p{L}\p{M}]+\z/u, word),
       do: {:hard, binary_part(body, 0, byte_size(body) - byte_size(word)), word}
  end

  defp words_with_marks(text), do: String.split(text, ~r/[^\p{L}\p{M}\-‐]+|[-‐]{2,}/u)

  # The last bytes of a line, from the first whole character in them.
  defp ending(body) when byte_size(body) <= @word_bytes, do: {body, true}

  defp ending(body),
    do: {whole_chars(binary_part(body, byte_size(body) - @word_bytes, @word_bytes)), false}

  defp whole_chars(<<byte, rest::binary>>) when byte in 0x80..0xBF, do: whole_chars(rest)
  defp whole_chars(text), do: text

  # `{indent, the other half of the word, what follows}`. The plain case, an unaccented word alone or with
  # its hyphen, is told byte by byte: a file made to be slow has a line like that for every few bytes.
  defp opening_word(<<first, _::binary>> = next, kind) when first in ?a..?z do
    size = ascii_letters(next, 0)

    case binary_part(next, size, byte_size(next) - size) do
      after_word when after_word in ["", "-"] ->
        halves("", binary_part(next, 0, size), after_word, kind)

      _ ->
        match_opening_word(next, kind)
    end
  end

  defp opening_word(next, kind), do: match_opening_word(next, kind)

  defp ascii_letters(<<byte, rest::binary>>, size) when byte in ?a..?z or byte in ?A..?Z,
    do: ascii_letters(rest, size + 1)

  defp ascii_letters(_rest, size), do: size

  defp match_opening_word(next, kind) do
    pattern =
      if kind == :soft,
        do: ~r/\A(\s*)(\p{L}[\p{L}\p{M}]*)(.*)\z/u,
        else: ~r/\A(\s*)(\p{Ll}[\p{L}\p{M}]*)(.*)\z/u

    case Regex.run(pattern, next) do
      [_, indent, second, after_word] -> halves(indent, second, after_word, kind)
      nil -> nil
    end
  end

  # A conjunction after a hyphen is not the rest of the word: `pre- and post-war`.
  defp halves(_indent, second, _after_word, :hard) when second in @conjunctions, do: nil
  defp halves(indent, second, after_word, _kind), do: {indent, second, after_word}

  defp join(:soft, _first, second, _compounds), do: second

  defp join(:hard, first, second, compounds) do
    hyphenated = first <> "-" <> second

    if String.contains?(first, ["-", "‐"]) or
         (MapSet.size(compounds) > 0 and MapSet.member?(compounds, normalize(hyphenated))),
       do: hyphenated,
       else: first <> second
  end
end

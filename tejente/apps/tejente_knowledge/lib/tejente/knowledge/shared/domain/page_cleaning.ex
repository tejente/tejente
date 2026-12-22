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
    otherwise it goes.
  """

  @conjunctions ~w(and or nor y o e u und oder et ou)

  @spec clean([String.t()]) :: [String.t()]
  def clean(pages) do
    pages = pages |> Enum.map(&lines/1) |> strip_furniture()
    compounds = compounds(pages)

    Enum.map(pages, fn page ->
      page |> join_hyphens(compounds) |> Enum.join("\n") |> tidy()
    end)
  end

  defp lines(page) do
    page
    |> String.replace(~r/[\x00-\x08\x0B-\x1F\x7F\x{AD}]/u, "")
    |> String.split("\n")
    |> Enum.map(&String.trim_trailing/1)
  end

  defp tidy(text),
    do: text |> String.replace(~r/\n{3,}/, "\n\n") |> String.trim("\n") |> blank_to_empty()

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
          do: {key(Enum.at(page, index), number), number, index}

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

  # The words written with a hyphen inside a line.
  defp compounds(pages) do
    for page <- pages,
        line <- page,
        [word] <- Regex.scan(~r/\p{L}+(?:[-‐]\p{L}+)+(?![-‐\p{L}])/u, line),
        into: MapSet.new(),
        do: normalize(word)
  end

  defp normalize(word), do: word |> String.downcase() |> String.replace("‐", "-")

  defp join_hyphens([], _compounds), do: []

  defp join_hyphens([line | rest], compounds) do
    with [_, before, first] <-
           Regex.run(~r/\A(.*?)((?:\p{L}+[-‐])*\p{L}[\p{L}\p{M}]+)[-‐]\z/u, line),
         {blank, [next | tail]} when length(blank) <= 1 <- Enum.split_while(rest, &(&1 == "")),
         [_, indent, second, after_word] <-
           Regex.run(~r/\A(\s*)(\p{Ll}[\p{L}\p{M}]*)(.*)\z/u, next),
         false <- second in @conjunctions do
      joined = before <> join(first, second, compounds)
      # what the word was followed by (a comma, a full stop) goes with it
      [_, punctuation, remainder] = Regex.run(~r/\A([^\s]*)\s*(.*)\z/us, after_word)
      joined = joined <> punctuation

      next_lines = if remainder == "", do: tail, else: [indent <> remainder | tail]

      case remainder do
        "" -> join_hyphens([joined | next_lines], compounds)
        _ -> [joined | join_hyphens(blank ++ next_lines, compounds)]
      end
    else
      _ -> [line | join_hyphens(rest, compounds)]
    end
  end

  defp join(first, second, compounds) do
    hyphenated = first <> "-" <> second

    if String.contains?(first, ["-", "‐"]) or
         MapSet.member?(compounds, normalize(hyphenated)),
       do: hyphenated,
       else: first <> second
  end
end

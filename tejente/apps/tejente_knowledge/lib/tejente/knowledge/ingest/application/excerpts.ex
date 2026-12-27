defmodule Tejente.Knowledge.Ingest.Application.Excerpts do
  @moduledoc """
  Where an excerpt is in the segments of its document (EV12), and what a segment is read with (EV11).
  """
  alias Tejente.Knowledge.Documents.Application.IndexFragments
  alias Tejente.Knowledge.Ingest.Application.Segments
  alias Tejente.Knowledge.Shared.Application.Context

  # What a segment of a document with pages is read with (EV11): the last title, the end of the
  # previous segment and the start of the next one. Nothing for text and Markdown.
  @context_chars 500

  def neighbours(segments, index) do
    case Enum.at(segments, index) do
      %{parts: _} = seg ->
        previous = if index > 0, do: Enum.at(segments, index - 1)
        following = Enum.at(segments, index + 1)

        Context.compact(%{
          last_title: if(!seg[:title], do: last_title(Enum.take(segments, index))),
          before: previous && last_words(previous.text),
          after: following && first_words(following.text)
        })

      _ ->
        %{}
    end
  end

  defp last_title(segments), do: segments |> Enum.reverse() |> Enum.find_value(& &1[:title])

  defp first_words(text) do
    case String.split_at(text, @context_chars) do
      {all, ""} -> all
      {head, tail} -> head |> Segments.cut_at_word(tail) |> String.trim_trailing()
    end
  end

  # The end of a text, read backwards so that the same cut applies.
  defp last_words(text),
    do: text |> String.reverse() |> first_words() |> String.reverse()

  # The parts of segment `index` the excerpt covers, as positions counted from its first part
  # (beyond its last one they are parts of the next segment); none when it is not there. Text and
  # Markdown have one part and no next one. With pages the excerpt may run into the next segment, but
  # must start in this one: what is only before or only after belongs to its neighbours. The first
  # place counts; a repetition takes the `nth` one after it, when there is one.
  def covered(segments, index, excerpt, nth \\ 0) do
    seg = Enum.at(segments, index)

    following =
      case {seg, Enum.at(segments, index + 1)} do
        {%{parts: _}, %{} = next} -> IndexFragments.parts(next)
        _ -> []
      end

    own = IndexFragments.parts(seg)
    texts = Enum.map(own ++ following, &normalize(&1.text))
    needle = normalize(excerpt)
    limit = own |> length() |> then(&Enum.take(texts, &1)) |> Enum.join(" ") |> byte_size()

    places =
      if needle == "",
        do: [],
        else:
          texts
          |> Enum.join(" ")
          |> :binary.matches(needle)
          |> Enum.filter(fn {start, _} -> start < limit end)

    case Enum.at(places, nth) || List.first(places) do
      {start, length} -> overlapping(texts, start, start + length)
      nil -> []
    end
  end

  defp overlapping(texts, from, to) do
    texts
    |> Enum.map_reduce(0, fn text, at ->
      {{at, at + byte_size(text)}, at + byte_size(text) + 1}
    end)
    |> elem(0)
    |> Enum.with_index()
    |> Enum.filter(fn {{first, last}, _} -> first < to and from < last end)
    |> Enum.map(&elem(&1, 1))
  end

  def normalize(s), do: s |> String.downcase() |> String.replace(~r/\s+/u, " ") |> String.trim()
end

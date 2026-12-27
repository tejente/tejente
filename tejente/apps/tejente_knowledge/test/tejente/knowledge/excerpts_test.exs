defmodule Tejente.Knowledge.ExcerptsTest do
  # Where the excerpt of a claim is in the segments of its document, and what a segment is read with.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Ingest.Application.Excerpts

  defp paged(texts, title \\ nil) do
    parts = for {page, text} <- texts, do: %{page: page, text: text}
    segment = %{text: Enum.map_join(parts, "\n\n", & &1.text), parts: parts}
    if title, do: Map.put(segment, :title, title), else: segment
  end

  test "EV12 an excerpt is found ignoring case and white space, in the parts it covers" do
    segments = [paged([{1, "Rock wool goes\non the facade."}, {2, "Cork goes inside."}])]

    assert Excerpts.covered(segments, 0, "ROCK  wool goes on") == [0]
    assert Excerpts.covered(segments, 0, "Cork goes") == [1]
    assert Excerpts.covered(segments, 0, "the facade. Cork") == [0, 1]
    assert Excerpts.covered(segments, 0, "glass wool") == []
    assert Excerpts.covered(segments, 0, " \n ") == []
  end

  test "EV12 with pages an excerpt may end in the next segment but must start in its own" do
    segments = [paged([{1, "Rock wool goes"}]), paged([{2, "on the facade."}])]

    assert Excerpts.covered(segments, 0, "wool goes on the") == [0, 1]
    assert Excerpts.covered(segments, 0, "the facade") == []
    assert Excerpts.covered(segments, 1, "wool goes on the") == []
  end

  test "EV12 without pages an excerpt never runs into the next segment" do
    segments = [%{text: "Rock wool goes"}, %{text: "on the facade."}]

    assert Excerpts.covered(segments, 0, "wool goes") == [0]
    assert Excerpts.covered(segments, 0, "wool goes on the") == []
  end

  test "IN21 a repeated excerpt is cited at its own place while there is one, else at the first" do
    segments = [paged([{1, "Use cork."}, {2, "Use wool."}, {3, "Use cork."}])]

    assert Excerpts.covered(segments, 0, "use cork") == [0]
    assert Excerpts.covered(segments, 0, "use cork", 1) == [2]
    assert Excerpts.covered(segments, 0, "use cork", 2) == [0]
  end

  test "EV11 a segment with pages is read with its neighbours, cut at a word, and the last title" do
    long = String.duplicate("word ", 200)

    segments = [
      paged([{1, long <> "end"}], "Facades"),
      paged([{2, "The middle."}]),
      paged([{3, "start " <> long}])
    ]

    around = Excerpts.neighbours(segments, 1)
    assert around.last_title == "Facades"
    assert String.ends_with?(around.before, "word end")
    assert String.starts_with?(around.after, "start word")

    for text <- [around.before, around.after] do
      assert String.length(text) in 490..500
      assert text |> String.split() |> Enum.all?(&(&1 in ~w(start word end)))
    end

    assert Excerpts.neighbours(segments, 0) |> Map.keys() == [:after]
  end

  test "EV11 a segment without pages is read alone" do
    assert Excerpts.neighbours([%{text: "one"}, %{text: "two"}], 0) == %{}
  end
end

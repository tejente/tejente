defmodule Tejente.Knowledge.SegmentCostTest do
  # EV15: a file may hold 20 MB of text and more, and it is cut in the server: the cost must grow with the
  # size, not with its square. The bound is generous, far from what the quadratic steps take.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Ingest.Application.RunImports

  defp cut(sections) do
    {micros, segments} = :timer.tc(fn -> RunImports.segment(sections, 4000) end)
    assert micros < 20_000_000, "took #{div(micros, 1000)} ms"
    segments
  end

  @tag timeout: 60_000
  test "EV15 a page of 20 MB without a break is cut in linear time" do
    segments = cut([%{page: 1, text: String.duplicate("word ", 4_000_000)}])
    assert length(segments) == 5_000
    assert Enum.all?(segments, &(String.length(&1.text) <= 4000))
  end

  @tag timeout: 120_000
  test "EV15 cuts that fall inside a word cost no more than those between words" do
    segments = cut([%{page: 1, text: String.duplicate("ab\n", 6_600_000)}])
    assert length(segments) == 4_952
    assert Enum.all?(segments, &String.ends_with?(&1.text, "ab"))
  end

  @tag timeout: 60_000
  test "EV15 millions of short paragraphs are cut in linear time, with pages and without" do
    text = String.duplicate("ab\n\n", 1_000_000)
    assert length(cut([%{page: 1, text: text}])) == 1_000
    assert length(cut([%{text: text}])) == 1_000
  end
end

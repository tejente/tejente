defmodule Tejente.Knowledge.PageCleaningTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.PageCleaning

  defp pages(bodies, header, footer) do
    for {body, n} <- Enum.with_index(bodies, 1),
        do: Enum.join([header.(n), "", body, "", footer.(n)], "\n")
  end

  @bodies ~w(alpha beta gamma delta)

  test "EV15 a header and a footer repeated on most pages are removed, page numbers included" do
    for number <- [
          & &1,
          &"- #{&1} -",
          &"#{&1} / 4",
          &"Page #{&1} of 4",
          &"pág. #{&1}",
          &"Página #{&1} de 4",
          &"Invented Manual        #{&1}",
          &"#{&1} | Invented Manual"
        ] do
      cleaned =
        PageCleaning.clean(pages(@bodies, fn _ -> "Invented Builders   Manual" end, number))

      assert cleaned == @bodies, "left something with #{inspect(number.(1))}: #{inspect(cleaned)}"
    end
  end

  test "EV15 page numbers that start later than the first page are still page numbers" do
    cleaned =
      PageCleaning.clean(pages(@bodies, fn n -> "Page #{n + 12}" end, fn _ -> "Draft" end))

    assert cleaned == @bodies
  end

  test "EV15 a line that repeats inside pages stays: only the first and last lines are looked at" do
    bodies = for word <- @bodies, do: "#{word} one\nCheck the seal.\n#{word} two"
    assert PageCleaning.clean(pages(bodies, fn _ -> "Head" end, fn _ -> "Foot" end)) == bodies
  end

  test "EV15 lines that differ by a number that is not the page stay" do
    bodies = for n <- [30, 10, 80, 20], do: "Article #{n}\nText #{n}\n#{n * 3} units"
    assert PageCleaning.clean(bodies) == bodies
  end

  test "EV15 a document of one or two pages keeps everything, and a line on half the pages stays" do
    two = ["Same title\nalpha\nSame foot", "Same title\nbeta\nSame foot"]
    assert PageCleaning.clean(two) == two
    assert PageCleaning.clean(["Only page\n1"]) == ["Only page\n1"]

    half = ["Head\na", "Head\nb", "Other\nc", "Else\nd"]
    assert PageCleaning.clean(half) == half
  end

  test "EV15 pages with no text keep their place" do
    assert PageCleaning.clean(["alpha", "  \n ", "gamma"]) == ["alpha", "", "gamma"]
  end

  test "EV15 a word cut by a hyphen at the end of a line is joined" do
    assert PageCleaning.clean(["the insu-\n\n  lation, of roofs"]) == [
             "the insulation,\n\n  of roofs"
           ]

    assert PageCleaning.clean(["the insu-\nlation"]) == ["the insulation"]

    assert PageCleaning.clean(["a rein-\nforced con-\ncrete wall"]) == [
             "a reinforced\nconcrete\nwall"
           ]

    assert PageCleaning.clean(["in-\nsula-\ntion"]) == ["insulation"]
  end

  test "EV15 a hyphen that belongs to the word stays" do
    # the file writes the word with its hyphen elsewhere
    assert PageCleaning.clean(["a well-known case, well-\nknown again"]) ==
             ["a well-known case, well-known\nagain"]

    assert PageCleaning.clean(["state-of-\nthe art"]) == ["state-of-the\nart"]
    assert PageCleaning.clean(["pre-\nand post-war"]) == ["pre-\nand post-war"]
    assert PageCleaning.clean(["the Smith-\nJones report"]) == ["the Smith-\nJones report"]
    assert PageCleaning.clean(["see items 1-\nthen stop"]) == ["see items 1-\nthen stop"]
    assert PageCleaning.clean(["alpha-\n\n\nbeta"]) == ["alpha-\n\nbeta"]
  end

  test "EV15 control characters and soft hyphens are dropped" do
    assert PageCleaning.clean(["a\u0000b\u00ADc\u0007"]) == ["abc"]
  end

  test "EV15 a word cut by a soft hyphen at the end of a line is joined" do
    assert PageCleaning.clean(["the insu\u00AD\nlation, then"]) == ["the insulation,\nthen"]
    assert PageCleaning.clean(["ex\u00AD  \n\n  ample"]) == ["example"]
    # the hyphen was only a place to cut: it is never written, whatever the file writes elsewhere
    assert PageCleaning.clean(["re-use it\nre\u00AD\nuse"]) == ["re-use it\nreuse"]
  end

  # The cleaning runs in the server: a generous bound, far from what a quadratic step takes.
  defp within(pages) do
    {micros, cleaned} = :timer.tc(fn -> PageCleaning.clean(pages) end)
    assert micros < 20_000_000, "took #{div(micros, 1000)} ms"
    cleaned
  end

  @tag timeout: 30_000
  test "EV15 one huge line of letters is cleaned in linear time" do
    line = String.duplicate("a", 1_000_000)
    assert within([line]) == [line]
  end

  @tag timeout: 30_000
  test "EV15 huge runs of spaces at the edges of pages are cleaned in linear time" do
    line = String.duplicate(" ", 200_000) <> "x"
    assert [_, _, _] = within([line, line, line])
  end

  @tag timeout: 30_000
  test "EV15 many hyphens are cleaned in linear time" do
    within([String.duplicate("ab-\n", 100_000)])
    within([String.duplicate("a-", 200_000) <> "\nb"])
    within([String.duplicate(String.duplicate("a", 199) <> "-\nb c\n", 3_000)])
    within([String.duplicate(String.duplicate("a", 99) <> "- ", 20_000)])
  end

  @tag timeout: 120_000
  test "EV15 only the first 100,000 lines with a hyphen are looked at, whatever the file holds" do
    # five times the cap; what the cap leaves alone says it is there, whatever the machine
    [cut] = within([String.duplicate("ab-\n", 500_000)])
    assert String.ends_with?(cut, "\nab-\nab-")

    # a word written with its hyphen only after the cap is not known when the cut one is joined
    inside = String.duplicate("a-b c-d\n", 250_000)
    [joined] = within(["the well-\nknown case\n" <> inside <> "well-known"])
    assert String.starts_with?(joined, "the wellknown\ncase\n")
  end

  @tag timeout: 30_000
  test "EV15 many empty pages and many short lines are cleaned in linear time" do
    within(List.duplicate("", 100_000) ++ [String.duplicate("a\n\n", 200_000)])
    within(List.duplicate("x 7\nbody\nfoot", 20_000))
  end
end

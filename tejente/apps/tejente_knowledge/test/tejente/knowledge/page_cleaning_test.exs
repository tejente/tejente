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
end

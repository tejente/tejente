defmodule Tejente.Knowledge.SkillDiffDomainTest do
  @moduledoc "SK36, SK37, SK41: the comparison of two sets of files. Pure."
  # not async: SK41 measures time, which the tests running beside it would add to
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Skills.Domain.{LineDiff, PackageDiff}

  defp file(path, data, fields \\ %{}),
    do: Map.merge(%{path: path, data: data, link: false, outside: false}, Map.new(fields))

  defp compare!(before, after_, opts \\ []) do
    assert {:ok, result} = PackageDiff.compare(before, after_, opts)
    result
  end

  defp one(before, after_) do
    assert %{files: [entry]} = compare!([file("f", before)], [file("f", after_)])
    entry
  end

  defp numbered(range), do: Enum.map_join(range, &"line #{&1}\n")

  test "SK36 added, removed and changed files are told apart, with their lines and counts" do
    before = [file("SKILL.md", "a\nb\nc\n"), file("old.txt", "bye\n"), file("same", "s")]
    after_ = [file("SKILL.md", "a\nB\nc\nd\n"), file("new.txt", "hi\n"), file("same", "s")]

    assert %{files: [skill, new, old]} = compare!(before, after_)

    assert %{path: "SKILL.md", change: :changed, added: 2, removed: 1} = skill
    assert skill.size_before == 6 and skill.size_after == 8
    assert skill.lines == "@@ -1,3 +1,4 @@\n a\n-b\n+B\n c\n+d"

    assert %{path: "new.txt", change: :added, added: 1, removed: 0, lines: "@@ -0,0 +1,1 @@\n+hi"} =
             new

    refute Map.has_key?(new, :size_before)
    assert %{path: "old.txt", change: :removed, added: 0, removed: 1} = old
    assert old.lines == "@@ -1,1 +0,0 @@\n-bye"
  end

  test "SK36 only the lines around a change are shown, in as many hunks as changes apart" do
    before = numbered(1..40)
    after_ = before |> String.replace("line 2\n", "two\n") |> String.replace("line 30\n", "")

    assert %{added: 1, removed: 2, lines: lines} = one(before, after_)

    assert lines ==
             "@@ -1,5 +1,5 @@\n line 1\n-line 2\n+two\n line 3\n line 4\n line 5\n" <>
               "@@ -27,7 +27,6 @@\n line 27\n line 28\n line 29\n-line 30\n line 31\n line 32\n line 33"
  end

  test "SK36 the line diff is the shortest one" do
    for seed <- 1..300 do
      :rand.seed(:exsss, {seed, 2, 3})

      pick = fn ->
        for _ <- 1..(:rand.uniform(9) - 1)//1, do: Enum.random(["a\n", "b\n", "c\n"])
      end

      {a, b} = {pick.(), pick.()}

      assert {:ok, ops, _} = LineDiff.diff(a, b, 1_000_000)
      assert for({op, line} <- apply_ops(ops, a, b), op != :ins, do: line) == a
      assert for({op, line} <- apply_ops(ops, a, b), op != :del, do: line) == b

      expected =
        List.myers_difference(a, b)
        |> Enum.reduce(0, fn
          {:eq, _}, n -> n
          {_, lines}, n -> n + length(lines)
        end)

      assert Enum.count(ops, &(&1 != :eq)) == expected, inspect({a, b})
    end
  end

  defp apply_ops([], [], []), do: []
  defp apply_ops([:eq | ops], [x | a], [x | b]), do: [{:eq, x} | apply_ops(ops, a, b)]
  defp apply_ops([:del | ops], [x | a], b), do: [{:del, x} | apply_ops(ops, a, b)]
  defp apply_ops([:ins | ops], a, [y | b]), do: [{:ins, y} | apply_ops(ops, a, b)]

  test "SK36 a missing final newline and line endings are changes that are seen" do
    assert one("a\n", "a").lines ==
             "@@ -1,1 +1,1 @@\n-a\n+a\n\\ No newline at end of file"

    assert one("a\nb\n", "a\r\nb\n").lines =~ "+a<U+000D>"
    assert one("a\r\nb\r\n", "a\r\nc\r\n").lines == "@@ -1,2 +1,2 @@\n a\n-b\n+c"
  end

  test "SK36 what cannot be seen is shown as its code point" do
    assert one("a\n", "a\u200B\e\t\n").lines =~ "+a<U+200B><U+001B>\t"
  end

  test "SK36 a binary file says that it changed, with its sha256" do
    assert %{binary: true, change: :changed, sha256_before: "sha256:" <> _, sha256_after: b} =
             entry = one(<<0, 1>>, <<0, 2>>)

    assert b != entry.sha256_before
    refute Map.has_key?(entry, :lines)
  end

  test "SK36 a file that becomes a symlink with the same bytes changed" do
    assert %{files: [%{change: :changed, symlink: true}]} =
             compare!([file("f", "x")], [file("f", "x", link: true)])
  end

  test "SK37 scripts by extension or first line, invisible characters and outside paths are marked" do
    after_ = [
      file("scripts/send.sh", "echo\n"),
      file("run", "#!/usr/bin/env python3\n"),
      file("bom", "\uFEFF#!/bin/sh\n"),
      file("notes.md", "read\u202Ethis\n"),
      file("plain.md", "\uFEFFa byte order mark is not hidden text ✔️\n"),
      file("../../x", "evil\n", outside: true),
      file("kept.sh", "echo\n")
    ]

    assert %{marks: marks} = compare!([file("kept.sh", "echo\n")], after_)
    assert Enum.sort(marks.scripts) == ["bom", "run", "scripts/send.sh"]
    assert marks.invisible == ["notes.md"]
    assert marks.outside == ["../../x"]
    assert marks.note =~ "may miss"
  end

  test "SK39 a restricted comparison gives names and kinds of change only, marked by name" do
    before = [file("a.sh", "secret-old\n"), file("gone", "g"), file("run", "#!/bin/sh\nold")]

    after_ = [
      file("a.sh", "secret-new\n"),
      file("run", "#!/bin/sh\nnew\u200B"),
      file("../up", "u", outside: true)
    ]

    result = compare!(before, after_, restricted: true, marks: :names)

    assert Enum.sort_by(result.files, & &1.path) == [
             %{path: "../up", change: :added},
             %{path: "a.sh", change: :changed},
             %{path: "gone", change: :removed},
             %{path: "run", change: :changed}
           ]

    assert result.marks.scripts == ["a.sh"]
    assert result.marks.outside == ["../up"]
    refute Map.has_key?(result.marks, :invisible)
    refute inspect(result) =~ "secret"
  end

  test "SK41 a very long line is cut at a character boundary and says so" do
    entry = one("x\n", String.duplicate("é", 300_000) <> "\n")

    assert entry.cut =~ "long"
    assert String.valid?(entry.lines)
    assert String.length(entry.lines) < 600
  end

  test "SK41 two texts of 20,000 lines all different answer at once, saying the lines were cut" do
    a = numbered(1..20_000)
    b = numbered(30_001..50_000)

    {micro, entry} = :timer.tc(fn -> one(a, b) end)

    assert micro < 2_000_000
    assert entry.cut =~ "too many"
    refute Map.has_key?(entry, :lines)
  end

  test "SK41 one change in 20,000 lines is shown" do
    a = numbered(1..20_000)
    b = String.replace(a, "line 10000\n", "other\n")
    assert %{added: 1, removed: 1, lines: lines} = one(a, b)
    assert lines =~ "+other"
  end

  test "SK41 the work of one comparison is bounded over many files and huge ones" do
    lines = fn salt -> Enum.map_join(1..1500, &"#{rem(&1 * salt, 7)}\n") end
    before = for i <- 1..300, do: file("f#{i}", lines.(3))
    after_ = for i <- 1..300, do: file("f#{i}", lines.(5))
    huge = [file("huge", :binary.copy("\n", 20_000_000))]

    {micro, result} = :timer.tc(fn -> compare!(before ++ huge, after_) end)

    assert micro < 5_000_000
    assert length(result.files) == 301
    assert Enum.any?(result.files, &(to_string(&1[:cut]) =~ "ask for it with path"))
    assert Enum.find(result.files, &(&1.path == "huge")).cut =~ "too large"
  end

  test "SK41 files of millions of lines are not split, however many there are" do
    before = for i <- 1..25, do: file("f#{i}", :binary.copy("\n", 1_900_000))
    after_ = for i <- 1..25, do: file("f#{i}", :binary.copy("\n", 1_900_001))

    {micro, result} = :timer.tc(fn -> compare!(before, after_) end)

    assert micro < 3_000_000
    assert Enum.all?(result.files, &(&1.cut =~ "too many lines"))
  end

  test "SK41 the limit counts code points: combining marks do not pass it" do
    line = "a" <> String.duplicate("\u0301", 499) <> "\n"
    result = compare!([], [file("f", String.duplicate(line, 1900))])

    assert [%{cut: cut, lines: lines}] = result.files
    assert cut =~ "limit"
    assert length(String.to_charlist(lines)) <= 60_000
  end

  test "SK36 a line that goes from CRLF to LF among mixed endings is seen" do
    assert one("x\r\ny\n", "x\ny\n").lines == "@@ -1,2 +1,2 @@\n-x<U+000D>\n+x\n y"
  end

  test "SK41 with path, a cut does not ask for path" do
    big = Enum.map_join(1..2000, &"#{&1} #{String.duplicate("z", 60)}\n")
    many = Enum.map_join(1..1900, &"a#{&1}\n")
    other = Enum.map_join(1..1900, &"b#{&1}\n")

    for {before, after_} <- [{[], [file("f", big)]}, {[file("f", many)], [file("f", other)]}] do
      assert %{files: [%{cut: cut}]} = compare!(before, after_, path: "f")
      refute cut =~ "with path"
    end
  end

  test "SK41 past the limit of the answer the list is whole, each cut file says so and path gives it" do
    big = fn tag -> Enum.map_join(1..600, &"#{tag} #{&1} #{String.duplicate("z", 60)}\n") end
    after_ = [file("a", big.("a")), file("b", big.("b")), file("c", big.("c"))]

    result = compare!([], after_)
    assert Enum.map(result.files, & &1.path) == ["a", "b", "c"]
    assert Enum.map(result.files, & &1.added) == [600, 600, 600]
    shown = result.files |> Enum.map(&String.length(&1[:lines] || "")) |> Enum.sum()
    assert shown in 55_000..60_000
    assert [a, b, c] = result.files
    refute Map.has_key?(a, :cut)
    assert b.cut =~ "path" and c.cut =~ "path"

    assert %{files: [%{path: "c", lines: lines} = only]} = compare!([], after_, path: "c")
    refute Map.has_key?(only, :cut)
    assert lines =~ "+c 600 "
    assert {:error, :unknown_path} = PackageDiff.compare([], after_, path: "nope")
  end
end

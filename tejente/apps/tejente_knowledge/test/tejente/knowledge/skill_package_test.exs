defmodule Tejente.Knowledge.SkillPackageTest do
  @moduledoc "SK34, SK35: the reader of packages. Every package is made in memory."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Skills.Application.PackageReader
  alias Tejente.Knowledge.Test.ZipFixture, as: Zip

  @max 50 * 1024 * 1024

  defp files!(bytes) do
    assert {:ok, files} = PackageReader.read(bytes)
    Map.new(files, &{&1.path, &1.data})
  end

  test "SK33 a zip gives its files without the common root folder, directories left out" do
    zip =
      Zip.zip([{"skill-1.0.0/", ""}, {"skill-1.0.0/SKILL.md", "a\n"}, {"skill-1.0.0/x/y", "b"}])

    assert files!(zip) == %{"SKILL.md" => "a\n", "x/y" => "b"}
  end

  test "SK33 what :zip writes is read, and a root that not every file shares stays" do
    {:ok, {_, zip}} = :zip.create(~c"s.zip", [{~c"a/one", "1"}, {~c"two", "2"}], [:memory])
    assert files!(zip) == %{"a/one" => "1", "two" => "2"}
    {:ok, {_, empty}} = :zip.create(~c"s.zip", [], [:memory])
    assert files!(empty) == %{}
  end

  test "SK33 a package that is only text is one SKILL.md" do
    assert files!("# Skill\n") == %{"SKILL.md" => "# Skill\n"}
  end

  test "SK34 stored entries, data descriptors and zip64 are read" do
    zip = Zip.zip([{"a", "stored", method: 0}, {"b", "later", descriptor: true}])
    assert files!(zip) == %{"a" => "stored", "b" => "later"}
    assert files!(Zip.zip([{"c", "big", zip64: true}], zip64: true)) == %{"c" => "big"}
  end

  test "SK34 the size a header declares and the number of entries it claims are not believed" do
    assert files!(Zip.zip([{"a", "twelve bytes", usize: 1}], count: 7)) == %{
             "a" => "twelve bytes"
           }
  end

  test "SK35 a zip that expands beyond 50 MB is refused, declaring 10 bytes, without expanding it whole" do
    bomb = :binary.copy(<<0>>, 200 * 1024 * 1024)
    zip = Zip.zip([{"bomb", "", raw: Zip.deflate(bomb), usize: 10, crc: 0}])

    assert {:error, {:too_large, expanded}} = PackageReader.read(zip)
    assert expanded > @max and expanded < @max + 1024 * 1024
  end

  test "SK35 the 50 MB count over the whole package, stored entries too" do
    half = :binary.copy("a", 26 * 1024 * 1024)
    assert {:error, {:too_large, _}} = PackageReader.read(Zip.zip([{"a", half}, {"b", half}]))
    assert {:error, {:too_large, _}} = PackageReader.read(:binary.copy("a", @max + 1))
  end

  test "SK35 more than 2,000 files are refused, whatever the end record claims; 2,000 are read" do
    entries = for i <- 1..2001, do: {"f#{i}", "", method: 0}
    assert {:error, :too_many_files} = PackageReader.read(Zip.zip(entries, count: 3))
    assert map_size(files!(Zip.zip(tl(entries)))) == 2000
  end

  test "SK35 two entries with the same path are refused, also spelled in another way" do
    for other <- ["a/b", "./a/b", "a//b", "a\\b", "a/c/../b"] do
      zip = Zip.zip([{"a/b", "1"}, {other, "2"}])
      assert {:error, {:repeated_path, _}} = PackageReader.read(zip), other
    end
  end

  test "SK34 an encrypted entry and an unknown compression say why the files are not listed" do
    assert {:unreadable, why} = PackageReader.read(Zip.zip([{"a", "x", flags: 1}]))
    assert why =~ "encrypted"
    assert {:unreadable, why} = PackageReader.read(Zip.zip([{"a", "x", method: 12, raw: "x"}]))
    assert why =~ "compression"
  end

  test "SK34 any other format is not opened" do
    for bytes <- [:zlib.gzip("tar"), <<0, 1, 2, 3>>, <<0xFF, 0xFE, "a">>, "text\0with NUL"] do
      assert {:unreadable, why} = PackageReader.read(bytes)
      assert why =~ "zip"
    end
  end

  test "SK34 damaged zips are never a crash nor listed in part" do
    good = Zip.zip([{"a", "hello hello hello"}, {"b", "world"}])

    damaged = [
      "PK\x03\x04",
      "PK\x03\x04 and then nothing that looks like a zip",
      Zip.zip([{"a", "x", crc: 1}]),
      Zip.zip([{"a", "hello hello", csize: 2}]),
      Zip.zip([{"a", "hello", csize: 100_000}]),
      Zip.zip([{"a", "x", raw: <<0xFF, 0xFF, 0xFF>>}]),
      Zip.zip([{"a", "x", local_name: "other"}]),
      Zip.zip([{"a", "x"}], gap: :binary.copy("hidden", 20)),
      "PK\x03\x04" <> good,
      binary_part(good, 0, byte_size(good) - 5),
      binary_part(good, 0, 40)
    ]

    for bytes <- damaged do
      assert {:unreadable, why} = PackageReader.read(bytes), inspect(bytes, limit: 20)
      assert is_binary(why)
    end

    # every truncation and every flipped byte answers, one way or another
    for n <- 0..byte_size(good) do
      assert elem(PackageReader.read(binary_part(good, 0, n)), 0) in [:ok, :unreadable, :error]
    end

    for n <- 0..(byte_size(good) - 1) do
      <<a::binary-size(^n), byte, b::binary>> = good
      broken = <<a::binary, Bitwise.bxor(byte, 0xFF), b::binary>>
      assert elem(PackageReader.read(broken), 0) in [:ok, :unreadable, :error], "byte #{n}"
    end
  end

  test "SK34 an entry that lies inside another one is not expanded" do
    <<inner::binary-size(32), _::binary>> = Zip.zip([{"b", "x", method: 0}])
    zip = Zip.zip([{"a", inner, method: 0}, {"b", "x", method: 0, at: 31}])

    assert {:unreadable, why} = PackageReader.read(zip)
    assert why =~ "damaged"
  end

  test "SK37 a path that leaves the folder is marked, keeps its name and does not change the root" do
    zip = Zip.zip([{"s/SKILL.md", "a"}, {"../../x", "evil"}, {"/etc/y", "z"}, {"C:\\w", "w"}])
    assert {:ok, files} = PackageReader.read(zip)

    assert Map.new(files, &{&1.path, &1.outside}) == %{
             "SKILL.md" => false,
             "../../x" => true,
             "/etc/y" => true,
             "C:/w" => true
           }
  end

  test "SK37 a symlink is told apart and marked when its target leaves the folder" do
    link = 0o120777 * 65_536
    zip = Zip.zip([{"s/in", "other", attrs: link}, {"s/out", "../../etc", attrs: link}])
    assert {:ok, files} = PackageReader.read(zip)

    assert Enum.map(files, &{&1.path, &1.link, &1.outside}) == [
             {"in", true, false},
             {"out", true, true}
           ]
  end

  test "SK34 names that are not UTF-8, carry control or invisible characters are shown escaped" do
    zip = Zip.zip([{<<"a", 0xFF>>, "1"}, {"b\nc", "2"}, {"d\u202Ee", "3"}])
    assert Enum.sort(Map.keys(files!(zip))) == ["a\\xFF", "b\\u{A}c", "d\\u{202E}e"]
    assert {:unreadable, _} = PackageReader.read(Zip.zip([{"a\0b", "1"}]))
    assert {:unreadable, _} = PackageReader.read(Zip.zip([{String.duplicate("n", 600), "1"}]))
  end

  test "SK34 a zip inside the zip is just a binary file" do
    inner = Zip.zip([{"deep", "x"}])
    assert files!(Zip.zip([{"inner.zip", inner}])) == %{"inner.zip" => inner}
  end

  describe "what an unzip would write and the directory hides (SK34)" do
    defp unicode_path(of, name),
      do:
        <<0x7075::little-16, byte_size(name) + 5::little-16, 1, :erlang.crc32(of)::little-32,
          name::binary>>

    # the local record of one stored entry
    defp record(name, data) do
      zip = Zip.zip([{name, data, method: 0}])
      binary_part(zip, 0, 30 + byte_size(name) + byte_size(data))
    end

    defp unreadable!(zip) do
      assert {:unreadable, why} = PackageReader.read(zip)
      assert why =~ "damaged"
    end

    test "SK34 a directory size that swallows a second local header" do
      body = Zip.deflate("seen")
      raw = body <> record("evil.sh", "rm -rf")
      unreadable!(Zip.zip([{"a", "seen", raw: raw, local_csize: byte_size(body)}]))

      # with data descriptors the local header says nothing: the end of the stream does
      unreadable!(Zip.zip([{"a", "seen", raw: raw, descriptor: true}]))
    end

    test "SK34 a stored entry whose descriptor comes before the directory says it ends" do
      seen = "seen"

      early =
        seen <>
          <<0x08074B50::little-32, :erlang.crc32(seen)::little-32, 4::little-32, 4::little-32>> <>
          record("evil.sh", "rm -rf")

      unreadable!(Zip.zip([{"a", early, method: 0, descriptor: true}]))
    end

    test "SK34 bytes after the end of the deflate stream" do
      unreadable!(Zip.zip([{"a", "seen", raw: Zip.deflate("seen") <> record("evil.sh", "x")}]))
      unreadable!(Zip.zip([{"a", "seen", raw: Zip.deflate("seen") <> "more"}]))
    end

    test "SK34 a local header that says another thing than the directory" do
      for opts <- [
            [local_flags: 0x800],
            [local_method: 0],
            [local_crc: 1],
            [local_csize: 1]
          ] do
        unreadable!(Zip.zip([{"a", "seen", opts}]))
      end
    end

    test "SK34 a Unicode path that gives another name, in either header" do
      evil = unicode_path("a", "evil.sh")
      unreadable!(Zip.zip([{"a", "x", local_extra: evil}]))
      unreadable!(Zip.zip([{"a", "x", extra: evil}]))
      unreadable!(Zip.zip([{"a/", "x", extra: unicode_path("a/", "a")}]))

      same = unicode_path("a", "a")
      assert files!(Zip.zip([{"a", "x", extra: same, local_extra: same}])) == %{"a" => "x"}
    end

    test "SK34 a directory entry that carries data" do
      unreadable!(Zip.zip([{"a/", "hidden"}, {"b", "x"}]))
    end
  end

  describe "zips of the tools of a computer (SK34)" do
    alias Tejente.Knowledge.Test.ToolZips

    @tree %{"SKILL.md" => "# Skill\nstep one\n", "scripts/envío.sh" => "echo hi\n"}

    test "SK34 are all read: zip, to a pipe too, Python streamed and git archive" do
      for tool <- [:infozip, :streamed, :pystream, :pystream0, :git] do
        assert files!(ToolZips.bytes(tool)) == @tree, inspect(tool)
      end
    end

    test "SK34 the zeros tar pads a zip to a pipe with are not part of it" do
      zip = Zip.zip([{"a", "x"}])
      assert files!(zip <> :binary.copy(<<0>>, 8_585)) == %{"a" => "x"}
      unreadable!(zip <> :binary.copy(<<0>>, 100) <> "more")
      unreadable!(zip <> :binary.copy(<<0>>, 20_000))
    end

    test "SK34 a zip64 record with plain values, as zip writes from its standard input" do
      assert files!(ToolZips.bytes(:stdin)) == %{"-" => "x"}
      assert files!(Zip.zip([{"a", "x"}], zip64: true, plain: true)) == %{"a" => "x"}
      unreadable!(Zip.zip([{"a", "x"}], zip64: true, plain: true, plain_start: 1))
    end

    test "SK33 a zip of Finder shares its root with the resource forks beside it" do
      files = files!(ToolZips.bytes(:ditto))
      assert Map.take(files, Map.keys(@tree)) == @tree

      assert Enum.sort(Map.keys(files) -- Map.keys(@tree)) == [
               "__MACOSX/._SKILL.md",
               "__MACOSX/._scripts",
               "__MACOSX/scripts/._envío.sh"
             ]

      own = Zip.zip([{"s/SKILL.md", "a"}, {"__MACOSX/._s", "fork"}])
      assert files!(own) == %{"SKILL.md" => "a", "__MACOSX/._" => "fork"}
      # forks alone decide no root
      assert files!(Zip.zip([{"__MACOSX/s/._a", "f"}])) == %{"__MACOSX/s/._a" => "f"}
    end

    test "SK35 two names that become one once the root is left out are a repeated path" do
      zip = Zip.zip([{"s/C:x", "1"}, {"C:x", "2"}])
      assert {:error, {:repeated_path, "C:x"}} = PackageReader.read(zip)
    end
  end

  describe "memory (SK35)" do
    @symlink 0o120777 * 65_536

    # runs `fun` in a process that dies when its heap passes 20 million words
    defp bounded!(fun) do
      limit = %{size: 20_000_000, kill: true, error_logger: false}
      {pid, ref} = :erlang.spawn_opt(fun, [:monitor, {:max_heap_size, limit}])
      assert_receive {:DOWN, ^ref, :process, ^pid, reason}, 60_000
      assert reason == :normal
    end

    test "SK37 a symlink target of megabytes is outside and is not split" do
      zip = Zip.zip([{"l", :binary.copy("a/", 20 * 1024 * 1024), attrs: @symlink}])

      bounded!(fn -> {:ok, [%{outside: true}]} = PackageReader.read(zip) end)

      assert {:ok, [%{outside: true}]} =
               PackageReader.read(Zip.zip([{"l", String.duplicate("a", 4097), attrs: @symlink}]))

      assert {:ok, [%{outside: false}]} =
               PackageReader.read(Zip.zip([{"l", "a", attrs: @symlink}]))
    end

    test "SK35 reading and comparing the largest contents takes no memory in proportion to them" do
      mb = 1024 * 1024

      for data <- [
            :binary.copy("\n", 40 * mb),
            :binary.copy("a\r\n", 13 * mb),
            :binary.copy("\uFEFF", 13 * mb),
            :binary.copy("\u200B", 13 * mb),
            :binary.copy("/", 40 * mb),
            :binary.copy(<<0>>, 40 * mb)
          ] do
        zip = Zip.zip([{"s/a", data}, {"s/b.sh", "#!x"}])

        bounded!(fn ->
          {:ok, files} = PackageReader.read(zip)
          {:ok, _} = Tejente.Knowledge.Skills.Domain.PackageDiff.compare([], files)
        end)
      end
    end
  end
end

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

  test "SK34 a size or a number of entries that is not the real one is not one reading" do
    for zip <- [
          Zip.zip([{"a", "twelve bytes", usize: 1}]),
          Zip.zip([{"a", "x"}], count: 7),
          Zip.zip([{"a", "x"}, {"b", "y"}], count: 1)
        ] do
      assert {:unreadable, why} = PackageReader.read(zip)
      assert why =~ "damaged"
    end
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

  test "SK35 two names that a disk may write as one file are a repeated path, in either order" do
    for {one, other} <- [
          {"SKILL.md", "skill.md"},
          {"caf\u00E9", "cafe\u0301"},
          {"strasse", "stra\u00DFe"},
          {"A/x", "a/x"},
          {"s/SKILL.md", "s/../SKILL.md"},
          {"a/b", "a/c/../../a/B"},
          {"s/x", "s/y/../x"}
        ],
        pair <- [[one, other], [other, one]] do
      zip = Zip.zip(Enum.map(pair, &{&1, &1}))
      assert {:error, {:repeated_path, path}} = PackageReader.read(zip), inspect(pair)
      assert is_binary(path)
    end
  end

  test "SK35 a file that is also a folder of another entry is a repeated path, in either order" do
    link = 0o120777 * 65_536

    for entries <- [
          [{"run", "1"}, {"run/x", "2"}],
          [{"Run", "1"}, {"run/x", "2"}],
          [{"run", "1"}, {"run/", ""}],
          [{"s/run", "1"}, {"s/run.sh", "3"}, {"s/run/a/b", "2"}],
          [{"d", ".", attrs: link}, {"d/SKILL.md", "2"}]
        ],
        entries <- [entries, Enum.reverse(entries)] do
      assert {:error, {:repeated_path, _}} = PackageReader.read(Zip.zip(entries)),
             inspect(entries)
    end

    # folders may be spelled in any way, and a name may only start like another
    zip = Zip.zip([{"A/", ""}, {"a/", ""}, {"a/x", "1"}, {"a.x", "2"}, {"a/xy", "3"}])
    assert map_size(files!(zip)) == 3
    assert files!(Zip.zip([{"x/../x", "1"}, {"y", "2"}])) |> map_size() == 2
  end

  test "SK35 names that become one file once the root is left out are a repeated path" do
    for entries <- [
          [{"s/skill.md", "1"}, {"../SKILL.md", "2"}],
          [{"s/run/", ""}, {"s/a", "1"}, {"../run", "2"}],
          [{"s/a", "1"}, {"__MACOSX/s/._a", "2"}, {"__MACOSX/._A", "3"}]
        ] do
      assert {:error, {:repeated_path, _}} = PackageReader.read(Zip.zip(entries)),
             inspect(entries)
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
    zip = Zip.zip([{<<"a", 0xFF>>, "1"}, {"d\u202Ee", "3"}])
    assert Enum.sort(Map.keys(files!(zip))) == ["a\\xFF", "d\\u{202E}e"]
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

    test "SK34 an extra that tar makes a symlink from, in either header" do
      extra =
        <<0x6C78::little-16, 7::little-16, 5, 0x031E::little-16, 0o120777 * 65_536::little-32>>

      unreadable!(Zip.zip([{"a", "x", local_extra: extra}]))
      unreadable!(Zip.zip([{"a", "x", extra: extra}]))
    end

    test "SK34 a directory entry that carries data" do
      unreadable!(Zip.zip([{"a/", "hidden"}, {"b", "x"}]))
    end
  end

  describe "one possible reading (SK34)" do
    @eocd <<0x50, 0x4B, 5, 6>>

    defp with_comment(zip, comment) do
      head = binary_part(zip, 0, byte_size(zip) - 2)
      head <> <<byte_size(comment)::little-16>> <> comment
    end

    defp put(bytes, at, new) do
      n = byte_size(new)
      <<head::binary-size(^at), _::binary-size(^n), tail::binary>> = bytes
      head <> new <> tail
    end

    defp at!(bytes, signature) do
      [{at, _} | _] = :binary.matches(bytes, signature)
      at
    end

    defp descriptor(data, csize, usize),
      do:
        <<0x08074B50::little-32, :erlang.crc32(data)::little-32, csize::little-32,
          usize::little-32>>

    defp stored(data), do: Zip.zip([{"a", data, method: 0, descriptor: true}])

    test "SK34 only the last end record counts, and it must end the file" do
      inner = Zip.zip([{"evil.sh", "rm -rf"}])
      zip = Zip.zip([{"innocent", "x"}])
      unreadable!(with_comment(zip, inner <> "j"))
      unreadable!(with_comment(zip, inner))
    end

    test "SK34 a comment that holds the signature of an end record or a locator" do
      zip = Zip.zip([{"a", "x"}])
      assert files!(with_comment(zip, "a note")) == %{"a" => "x"}

      for signature <- [@eocd, <<0x50, 0x4B, 6, 6>>, <<0x50, 0x4B, 6, 7>>] do
        unreadable!(with_comment(zip, "a " <> signature <> " note"))
        unreadable!(Zip.zip([{"a", "x", comment: "a " <> signature <> " note"}]))
      end
    end

    test "SK34 a zip64 record with a sector that holds a second directory" do
      zip = Zip.zip([{"a", "seen"}], zip64: true)
      record = at!(zip, <<0x50, 0x4B, 6, 6>>)
      locator = at!(zip, <<0x50, 0x4B, 6, 7>>)
      other = Zip.zip([{"evil.sh", "rm -rf"}], zip64: true)
      sector = binary_part(other, 0, at!(other, <<0x50, 0x4B, 6, 7>>))

      <<head::binary-size(^locator), tail::binary>> =
        put(zip, record + 4, <<44 + byte_size(sector)::little-64>>)

      unreadable!(head <> sector <> tail)
    end

    test "SK34 disk numbers of a zip in several parts" do
      zip = Zip.zip([{"a", "x"}])
      eocd = at!(zip, @eocd)
      central = at!(zip, <<0x50, 0x4B, 1, 2>>)

      for at <- [eocd + 4, eocd + 6, central + 34] do
        unreadable!(put(zip, at, <<1, 0>>))
      end

      z64 = Zip.zip([{"a", "x"}], zip64: true)
      record = at!(z64, <<0x50, 0x4B, 6, 6>>)
      locator = at!(z64, <<0x50, 0x4B, 6, 7>>)

      for at <- [record + 16, record + 20, locator + 4] do
        unreadable!(put(z64, at, <<1, 0, 0, 0>>))
      end

      unreadable!(put(z64, locator + 16, <<2, 0, 0, 0>>))
      # the two counts of the zip64 record
      unreadable!(put(z64, record + 24, <<7::little-64>>))
      unreadable!(put(z64, record + 32, <<7::little-64>>))
    end

    test "SK34 a stored entry that a reader going by the CRC would end early" do
      seen = "innocent\n"
      hidden = record("evil.sh", "rm -rf")
      crc = :erlang.crc32(seen)
      n = byte_size(seen)

      for early <- [
            descriptor(seen, 999, 999),
            <<crc::little-32, n::little-32, n::little-32>>,
            <<crc::little-32, n::little-64, n::little-64>>
          ] do
        unreadable!(stored(seen <> early <> hidden))
      end

      # also the second of many, and before a directory header
      unreadable!(stored("PK\x07\x08 " <> seen <> descriptor("PK\x07\x08 " <> seen, 1, 1)))
      unreadable!(stored(seen <> <<crc::little-32, n::little-32, n::little-32>> <> "PK\x01\x02"))
    end

    test "SK34 signatures that end nothing are data, and a million are read in one pass" do
      for signature <- ["PK\x07\x08", "PK\x03\x04"] do
        data = :binary.copy(signature, 1_000_000)
        assert files!(stored(data)) == %{"a" => data}
      end

      inner =
        Zip.zip([
          {"b", "x", method: 0, descriptor: true},
          {"c", "yy", method: 0, descriptor: true}
        ])

      assert files!(Zip.zip([{"in.zip", inner, method: 0, descriptor: true}])) ==
               %{"in.zip" => inner}
    end

    test "SK34 names that unzip rewrites" do
      for name <- ["b\nc", "b\x7Fc", "b\u0085c", "a;1", "a;", "s;22/x"] do
        assert {:unreadable, why} = PackageReader.read(Zip.zip([{name, "x"}])), inspect(name)
        assert why =~ "unzip"
      end

      assert Map.keys(files!(Zip.zip([{"a;b", "1"}, {"a;1.txt", "2"}]))) |> Enum.sort() ==
               ["a;1.txt", "a;b"]
    end

    test "SK34 only the exact descriptor of an entry may follow its data" do
      data = "seen"
      crc = :erlang.crc32(data)
      csize = byte_size(Zip.deflate(data))

      for trailer <- [
            <<0x08074B50::little-32, crc::little-32, csize::little-32, 4::little-32>>,
            <<crc::little-32, csize::little-32, 4::little-32>>,
            <<0x08074B50::little-32, crc::little-32, csize::little-64, 4::little-64>>,
            <<crc::little-32, csize::little-64, 4::little-64>>
          ] do
        zip = Zip.zip([{"a", data, descriptor: true, trailer: trailer}, {"b", "y"}])
        assert files!(zip) == %{"a" => data, "b" => "y"}
      end

      for trailer <- [
            "",
            <<crc + 1::little-32, csize::little-32, 4::little-32>>,
            <<crc::little-32, csize + 1::little-32, 4::little-32>>,
            <<crc::little-32, csize::little-32, 5::little-32>>,
            <<crc::little-32, csize::little-32, 4::little-32, 0>>
          ] do
        unreadable!(Zip.zip([{"a", data, descriptor: true, trailer: trailer}]))
        unreadable!(Zip.zip([{"a", data, descriptor: true, trailer: trailer}, {"b", "y"}]))
      end

      unreadable!(Zip.zip([{"a", data}], gap: "hidden"))
      unreadable!(Zip.zip([{"a", data, after: "hidden"}, {"b", "y"}]))

      unreadable!(
        Zip.zip([{"a", data, after: <<crc::little-32, csize::little-32, 4::little-32>>}])
      )
    end

    test "SK34 a local header with a descriptor that gives other sizes" do
      for opts <- [[local_crc: 1], [local_csize: 1], [local_usize: 1]] do
        unreadable!(Zip.zip([{"a", "seen", [descriptor: true] ++ opts}]))
      end
    end

    test "SK34 a zip64 extra that gives other sizes than its header, or a broken extra" do
      other = <<1::little-16, 16::little-16, 4::little-64, 1::little-64>>
      unreadable!(Zip.zip([{"a", "seen", method: 0, local_extra: other}]))
      unreadable!(Zip.zip([{"a", "seen", method: 0, extra: other}]))

      same = <<1::little-16, 16::little-16, 4::little-64, 4::little-64>>
      assert files!(Zip.zip([{"a", "seen", method: 0, local_extra: same, extra: same}]))
      unreadable!(Zip.zip([{"a", "seen", method: 0, local_extra: same <> same}]))
      unreadable!(Zip.zip([{"a", "x", local_extra: <<1::little-16, 16::little-16, 0>>}]))
      unreadable!(Zip.zip([{"a", "x", extra: <<9::little-16, 16::little-16, 1>>}]))
    end

    test "SK34 entries that share a header are refused before their extras are read" do
      extra = :binary.copy(<<9, 0, 0, 0>>, 16_000)
      first = {"a/", "", method: 0, local_extra: extra}
      zip = Zip.zip([first | List.duplicate({"a/", "", method: 0, at: 0}, 9_998)])

      {:reductions, before} = Process.info(self(), :reductions)
      unreadable!(zip)
      {:reductions, spent} = Process.info(self(), :reductions)
      assert spent - before < 20_000_000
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

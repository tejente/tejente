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

  test "SK34 an entry is a directory only when its two names say so" do
    name = "a/"
    unicode = <<1, :erlang.crc32(name)::little-32, "a">>
    extra = <<0x7075::little-16, byte_size(unicode)::little-16, unicode::binary>>

    assert files!(Zip.zip([{name, "written by some", extra: extra}])) == %{
             "a" => "written by some"
           }
  end

  test "SK34 a zip inside the zip is just a binary file" do
    inner = Zip.zip([{"deep", "x"}])
    assert files!(Zip.zip([{"inner.zip", inner}])) == %{"inner.zip" => inner}
  end
end

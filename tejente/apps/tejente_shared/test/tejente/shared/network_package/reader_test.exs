defmodule Tejente.Shared.NetworkPackage.ReaderTest do
  use ExUnit.Case, async: true

  import Tejente.Shared.Test.PackageWorld

  alias Tejente.Shared.NetworkPackage.Reader

  defp open(path, limits \\ []),
    do: Reader.open(path, collections: collections(), limits: limits)

  defp checked(path, limits \\ []) do
    with {:ok, package} <- open(path, limits) do
      result = Reader.verify(package)
      Reader.close(package)
      result
    end
  end

  defp reason(path, limits \\ []) do
    assert {:error, {reason, _detail}} = checked(path, limits)
    reason
  end

  defp with_entry(name, content \\ "x", options \\ []),
    do: zip(entries() ++ [{name, content, options}])

  defp replacing(name, content, options),
    do:
      zip(
        Enum.map(entries(), fn
          {^name, _} -> {name, content, options}
          entry -> entry
        end)
      )

  @claims "data/knowledge.claims.jsonl"

  test "NP10 a zip built by hand that keeps to the format is taken" do
    assert checked(zip(entries())) == :ok
  end

  test "NP10 a path out of the package is refused" do
    assert reason(with_entry("files/../../evil")) == :path_traversal
    assert reason(with_entry("..")) == :path_traversal
    assert reason(with_entry("data/./knowledge.claims.jsonl")) == :path_traversal
  end

  test "NP10 an absolute path is refused" do
    assert reason(with_entry("/etc/passwd")) == :absolute_path
    assert reason(with_entry("C:/evil")) == :absolute_path
  end

  test "NP10 a backslash in a name is refused" do
    assert reason(with_entry("files\\evil")) == :backslash
  end

  test "NP10 an unexpected name, a directory included, is refused" do
    for name <- [
          "evil.sh",
          "files/",
          "data/other.txt",
          "files/abc",
          "Manifest.json",
          "data/a\0.jsonl"
        ] do
      assert reason(with_entry(name)) == :unexpected_entry, inspect(name)
    end
  end

  test "NP10 an entry the manifest does not list is refused" do
    assert reason(with_entry("files/" <> sha("hidden"), "hidden")) == :unexpected_entry
  end

  test "NP11 a link is refused, and so is anything that is not a file" do
    link = [external: 0o120777 * 0x10000]
    assert reason(replacing(@claims, ~s({"id":"c1"}\n), link)) == :link

    assert reason(replacing(@claims, ~s({"id":"c1"}\n), external: 0o010644 * 0x10000)) ==
             :not_a_file
  end

  test "NP11 a repeated entry is refused" do
    assert reason(zip(entries() ++ [{@claims, ~s({"id":"c2"}\n)}])) == :duplicate_entry
  end

  test "NP11 an encrypted entry, another method or a data descriptor is refused" do
    assert reason(with_entry("files/" <> sha("x"), "x", flags: 1)) == :encrypted
    assert reason(with_entry("files/" <> sha("x"), "x", method_code: 12)) == :unsupported_method
    assert reason(with_entry("files/" <> sha("x"), "x", flags: 8)) == :data_descriptor
  end

  test "NP11 a local header that disagrees with the central directory is refused" do
    content = ~s({"id":"c1"}\n)

    for options <- [[local_name: "data/knowledge.claimz.jsonl"], [local_declared: 99]] do
      assert reason(replacing(@claims, content, options)) == :header_mismatch, inspect(options)
    end
  end

  test "NP11 bytes that no entry of the central directory accounts for are refused" do
    assert reason(zip(entries(), prefix: "PK\x03\x04 hidden")) == :unaccounted_bytes
    assert reason(zip(entries(), comment: "hello")) == :truncated
  end

  test "NP12 a file that is not a zip, or a truncated one, is refused" do
    path = temp("plain.zip")
    File.write!(path, "this is not a zip at all, just some text")
    assert reason(path) == :not_a_package

    whole = File.read!(good_package())

    for keep <- [byte_size(whole) - 1, byte_size(whole) - 22, div(byte_size(whole), 2), 5] do
      File.write!(path, binary_part(whole, 0, keep))
      assert reason(path) == :truncated, "kept #{keep}"
    end

    File.write!(path, "")
    assert reason(path) == :not_a_package
    assert {:error, {:unreadable, :enoent}} = open(path <> ".gone")
  end

  test "NP12 a size other than the one the manifest states is refused" do
    assert reason(replacing(@claims, ~s({"id":"c1","more":true}\n), [])) == :size_mismatch
  end

  test "NP12 data that is not of the size its headers declare is refused" do
    real = String.duplicate(~s({"id":"c1"}\n), 100)
    listed = ~s({"id":"c1"}\n)
    options = [method: :deflate, declared: byte_size(listed), crc: :erlang.crc32(listed)]
    assert reason(replacing(@claims, real, options)) == :size_mismatch
  end

  test "NP12 a content other than its sha256 is refused" do
    assert reason(replacing(@claims, ~s({"id":"c9"}\n), [])) == :hash_mismatch
    assert reason(replacing("files/" <> sha("abc"), "abd", [])) == :hash_mismatch
  end

  test "NP12 a wrong CRC is refused" do
    assert reason(replacing(@claims, ~s({"id":"c1"}\n), crc: 1)) == :corrupt
  end

  test "NP12 an entry that is not deflate, or a deflate cut short, is refused" do
    content = ~s({"id":"c1"}\n)

    assert reason(
             replacing(@claims, "\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF",
               method_code: 8
             )
           ) ==
             :corrupt

    cut = content |> deflate() |> binary_part(0, 5)

    assert reason(replacing(@claims, cut, method_code: 8, declared: byte_size(content))) in [
             :corrupt,
             :size_mismatch
           ]
  end

  test "NP12 a missing entry and a missing manifest are refused" do
    assert reason(zip(Enum.reject(entries(), &match?({@claims, _}, &1)))) == :missing_entry

    assert reason(zip(Enum.reject(entries(), &match?({"manifest.json", _}, &1)))) ==
             :missing_entry
  end

  test "NP12 another number of lines than the manifest counts, or a line that is no object, is refused" do
    two = entries([], %{"collections" => %{"knowledge.claims" => 2}})
    assert reason(zip(two)) == :count_mismatch

    for content <- ["[1]\n", "{\"id\":\n", ~s({"id":"c1"}), "\n"] do
      manifest_entries = [
        %{"path" => @claims, "size" => byte_size(content), "sha256" => sha(content)}
      ]

      crafted =
        [{@claims, content}] ++
          [List.last(entries([], %{"entries" => manifest_entries}))]

      assert reason(zip(crafted)) == :bad_line, inspect(content)
    end
  end

  test "NP13 an entry that expands as a compression bomb is refused" do
    bomb = :binary.copy(<<0>>, 2_000_000)
    path = with_entry("files/" <> sha(bomb), bomb, method: :deflate)
    assert reason(path, ratio_floor_bytes: 1_000_000) == :compression_bomb
  end

  test "NP13 many entries below the floor cannot expand without end together" do
    bomb = :binary.copy(<<0>>, 500_000)
    path = with_entry("files/" <> sha(bomb), bomb, method: :deflate)
    assert reason(path, total_ratio_floor_bytes: 100_000) == :compression_bomb
  end

  test "NP13 a line too long is refused" do
    assert reason(zip(entries()), max_line_bytes: 5) == :line_too_long
  end

  test "NP13 too many entries, an entry too large and a package too large are refused" do
    assert reason(zip(entries()), max_entries: 2) == :too_many_entries
    assert reason(zip(entries()), max_entry_bytes: 2) == :entry_too_large
    assert reason(zip(entries()), max_total_bytes: 10) == :package_too_large
    assert reason(zip(entries()), max_manifest_bytes: 10) == :entry_too_large
  end

  defp refused_and_closed(path, limits \\ []) do
    result = checked(path, limits)
    assert open_handles(path) == 0, "a handle stayed open after #{inspect(result)}"
    result
  end

  test "NP12 the handles of a file are counted" do
    path = good_package()
    assert open_handles(path) == 0
    {:ok, package} = open(path)
    assert open_handles(path) == 1
    Reader.close(package)
    assert open_handles(path) == 0
  end

  test "NP12 every refusal of open closes the file" do
    for path <- [
          zip(entries(), comment: "x"),
          with_entry("files/../x"),
          zip(entries([], %{"formatVersion" => 2})),
          zip_of_line("{}\n", ~s("x":#{String.duplicate("[", 200)}))
        ] do
      assert {:error, _} = refused_and_closed(path)
    end
  end

  test "NP12 a number too large to decode is refused in a line and in the manifest" do
    line = ~s({"n":) <> String.duplicate("7", 2_000_000) <> "}\n"
    manifest = ~s("x":) <> String.duplicate("7", 10_000_000)
    unchecked = [max_number_chars: 20_000_000]

    assert refused_and_closed(zip_of_line(line)) ==
             {:error, {:too_complex, "data/knowledge.claims.jsonl"}}

    assert refused_and_closed(zip_of_line("{}\n", manifest)) ==
             {:error, {:too_complex, "manifest.json"}}

    # and what the decoder itself cannot take is refused too, should a limit let it through
    assert refused_and_closed(zip_of_line(line), unchecked) ==
             {:error, {:bad_line, "data/knowledge.claims.jsonl"}}

    assert refused_and_closed(zip_of_line("{}\n", manifest), unchecked) ==
             {:error, {:bad_manifest, "json"}}
  end

  test "NP13 nesting, values and digits of a line or of the manifest are limited" do
    deep = fn n -> ~s({"a":) <> String.duplicate("[", n) <> String.duplicate("]", n) <> "}\n" end
    wide = fn n -> ~s({"a":[) <> Enum.map_join(1..n, ",", fn _ -> "1" end) <> "]}\n" end
    long = fn n -> ~s({"a":) <> String.duplicate("1", n) <> "}\n" end
    limits = [max_depth: 20, max_line_values: 50, max_number_chars: 30]
    line = {:error, {:too_complex, "data/knowledge.claims.jsonl"}}

    # the object itself is a level, a value for each of `{`, `[`, `:` and `,`
    assert checked(zip_of_line(deep.(19)), limits) == :ok
    assert checked(zip_of_line(deep.(20)), limits) == line
    assert checked(zip_of_line(wide.(48)), limits) == :ok
    assert checked(zip_of_line(wide.(49)), limits) == line
    assert checked(zip_of_line(long.(30)), limits) == :ok
    assert checked(zip_of_line(long.(31)), limits) == line

    # what a string says is text, whatever it looks like
    text =
      String.duplicate("[{,:", 100) <> ~s(\\"1234567890) <> String.duplicate("9", 100) <> "\\\\"

    assert checked(zip_of_line(~s({"a":"#{text}"}) <> "\n"), limits) == :ok

    for limits <- [[max_depth: 2], [max_manifest_values: 5], [max_number_chars: 1]] do
      assert refused_and_closed(zip(entries()), limits) ==
               {:error, {:too_complex, "manifest.json"}}
    end
  end

  test "NP12 a deflate stream with no final block, or with bytes after its end, is refused" do
    content = ~s({"id":"c1"}\n)
    corrupt = {:error, {:corrupt, @claims}}

    for data <- [
          deflate(content, :sync),
          deflate(content) <> "HIDDEN",
          deflate(content) <> :binary.copy("HIDDEN", 50_000),
          deflate(content) <> deflate("more")
        ] do
      assert checked(replacing(@claims, content, method_code: 8, data: data)) == corrupt
    end
  end

  test "NP6 a newer format is refused with its own reason" do
    path = zip(entries([], %{"formatVersion" => 2}))
    assert open(path) == {:error, {:newer_format, 2}}
  end
end

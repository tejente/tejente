defmodule Tejente.Shared.NetworkPackage.WriterTest do
  use ExUnit.Case, async: true

  import Tejente.Shared.Test.PackageWorld

  alias Tejente.Shared.NetworkPackage.{Reader, Writer}

  defp opened(path) do
    {:ok, package} = Reader.open(path, collections: collections())
    package
  end

  defp lines(package, name) do
    {:ok, read} = Reader.reduce_collection(package, name, [], &[&1 | &2])
    Enum.reverse(read)
  end

  defp run(command, args) do
    {output, status} = System.cmd(command, args, stderr_to_stdout: true)
    assert status == 0, output
    output
  end

  test "NP7 what was written is read back: the manifest, the lines and the files" do
    package = opened(good_package())

    assert package.manifest.network == network()
    assert package.manifest.collections == %{"knowledge.claims" => 2, "networks.roles" => 0}
    assert Reader.verify(package) == :ok

    assert lines(package, "knowledge.claims") == [
             %{"id" => "c1", "text" => "uno"},
             %{"id" => "c2", "text" => "dos\ncon salto"}
           ]

    assert lines(package, "networks.roles") == []

    assert Reader.reduce_file(package, sha("hello file"), "", &(&2 <> &1)) == {:ok, "hello file"}
    assert Reader.close(package) == :ok
  end

  test "NP7 each content is kept once" do
    path = temp("once.zip")
    {:ok, w} = Writer.create(path, writer_options())
    {:ok, w} = Writer.file(w, sha("same"), ["same"])
    {:ok, w} = Writer.file(w, sha("same"), ["same"])
    {:ok, manifest} = Writer.close(w)

    assert Map.keys(manifest.entries) == ["files/" <> sha("same")]
  end

  test "NP7 unzip and the zipfile of Python open the package" do
    path = good_package()

    assert run("unzip", ["-t", path]) =~ "No errors detected"

    script = """
    import sys, zipfile
    z = zipfile.ZipFile(sys.argv[1])
    assert z.testzip() is None
    print(",".join(sorted(z.namelist())))
    print(z.read("data/knowledge.claims.jsonl").decode().splitlines()[0])
    """

    output = run("python3", ["-I", "-c", script, path])
    assert output =~ "data/knowledge.claims.jsonl,data/networks.roles.jsonl,files/"
    assert output =~ ~s("text":"uno")
  end

  test "NP7 the writer refuses what the reader would refuse" do
    path = temp("refused.zip")

    {:ok, w} = Writer.create(path, writer_options(limits: [max_line_bytes: 20]))

    assert Writer.collection(w, "knowledge.claims", [%{"text" => String.duplicate("x", 40)}]) ==
             {:error, {:line_too_long, "data/knowledge.claims.jsonl"}}

    assert Writer.file(w, sha("a"), ["b"]) == {:error, {:hash_mismatch, "files/" <> sha("a")}}

    assert Writer.file(w, "../../etc/passwd", ["b"]) ==
             {:error, {:bad_name, "files/../../etc/passwd"}}

    assert {:error, {:bad_name, _}} = Writer.collection(w, "../x", [])

    {:ok, w2} = Writer.collection(w, "knowledge.claims", [])

    assert Writer.collection(w2, "knowledge.claims", []) ==
             {:error, {:duplicate_entry, "data/knowledge.claims.jsonl"}}

    assert Writer.abort(w2) == :ok
    refute File.exists?(path)
  end

  test "NP7 the writer stops at the limits of entries and sizes" do
    for {limits, reason} <- [
          {[max_entries: 1], :too_many_entries},
          {[max_entry_bytes: 2], :entry_too_large},
          {[max_total_bytes: 4], :package_too_large}
        ] do
      {:ok, w} = Writer.create(temp("limit.zip"), writer_options(limits: limits))

      result =
        with {:ok, w} <- Writer.file(w, sha("abc"), ["abc"]) do
          Writer.file(w, sha("def"), ["def"])
        end

      assert {:error, {^reason, _}} = result
    end
  end

  test "NP7 an entry that compresses more than a reader takes is stored as it is" do
    path = temp("flat.zip")
    limits = [max_ratio: 10, ratio_floor_bytes: 1_000]
    rows = for _ <- 1..2_000, do: %{"a" => "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}

    {:ok, w} = Writer.create(path, writer_options(limits: limits))
    {:ok, w} = Writer.collection(w, "knowledge.claims", rows)
    {:ok, w} = Writer.collection(w, "networks.roles", [%{"id" => "r"}])
    {:ok, _} = Writer.close(w)

    assert {:ok, package} = Reader.open(path, collections: collections(), limits: limits)
    assert Reader.verify(package) == :ok
    assert lines(package, "networks.roles") == [%{"id" => "r"}]
    assert File.stat!(path).size > 2_000 * 30
    assert run("unzip", ["-t", path]) =~ "No errors detected"
  end

  test "NP7 the writer refuses a line that is no object or too complex for the reader" do
    {:ok, w} = Writer.create(temp("rows.zip"), writer_options(limits: [max_depth: 5]))
    name = "data/knowledge.claims.jsonl"

    for row <- [[1, 2], "text", 7, nil, ~U[2027-01-01 00:00:00Z], %{"a" => <<255>>}] do
      assert Writer.collection(w, "knowledge.claims", [row]) == {:error, {:bad_line, name}},
             inspect(row)
    end

    assert Writer.collection(w, "knowledge.claims", [%{"a" => [[[[[]]]]]}]) ==
             {:error, {:too_complex, name}}

    long = String.duplicate("a", 100)
    assert {:error, {:bad_name, _}} = Writer.collection(w, "knowledge." <> long, [])
    Writer.abort(w)
  end

  test "NP7 the writer refuses a manifest the reader would refuse" do
    for {options, field} <- [
          {[tejente_version: ""], "tejenteVersion"},
          {[network: %{id: "", name: "A"}], "network.id"},
          {[network: %{id: "a", name: ""}], "network.name"},
          {[network: %{id: "a", name: <<255>>}], "network.name"}
        ] do
      path = temp("manifest.zip")

      assert Writer.create(path, Keyword.merge(writer_options(), options)) ==
               {:error, {:bad_manifest, field}}

      refute File.exists?(path)
    end

    {:ok, w} = Writer.create(temp("values.zip"), writer_options(limits: [max_manifest_values: 5]))
    assert Writer.close(w) == {:error, {:too_complex, "manifest.json"}}
    Writer.abort(w)
  end

  test "NP7 many entries that compress well never make the whole expand more than a reader takes" do
    path = temp("together.zip")
    limits = [max_ratio: 5, total_ratio_floor_bytes: 2_000, max_entries: 100]
    rows = List.duplicate(%{"a" => String.duplicate("a", 100)}, 20)
    names = for n <- 1..40, do: "knowledge.t#{n}"

    {:ok, w} = Writer.create(path, writer_options(limits: limits))

    w =
      Enum.reduce(names, w, fn name, w ->
        {:ok, w} = Writer.collection(w, name, rows)
        w
      end)

    {:ok, _} = Writer.close(w)

    assert {:ok, package} = Reader.open(path, collections: names, limits: limits)
    assert Reader.verify(package) == :ok
  end

  test "NP7 the package is readable by its user only" do
    path = temp("mode.zip")
    File.write!(path, "something else, readable by all")
    File.chmod!(path, 0o644)

    {:ok, w} = Writer.create(path, writer_options())
    assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    {:ok, _} = Writer.close(w)
    assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
  end

  test "NP7 a spool left by an earlier run is not copied into the package" do
    path = temp("spool.zip")
    File.write!(path <> ".spool", String.duplicate("SOMEBODY ELSE'S ROWS", 10_000))
    limits = [max_ratio: 10, ratio_floor_bytes: 100]
    rows = List.duplicate(%{"a" => String.duplicate("a", 100)}, 100)

    {:ok, w} = Writer.create(path, writer_options(limits: limits))
    {:ok, w} = Writer.collection(w, "knowledge.claims", rows)
    {:ok, _} = Writer.close(w)

    refute File.read!(path) =~ "SOMEBODY"
    refute File.exists?(path <> ".spool")
    {:ok, package} = Reader.open(path, collections: collections(), limits: limits)
    assert Reader.verify(package) == :ok
  end

  test "NP13 the largest rows the network writes are within the limits" do
    # an import of a text of 25 MB (ingest reads no larger file), in segments
    segment = %{"$am" => %{"title" => "Section", "text" => String.duplicate("word\n", 800)}}

    job = %{
      "network_id" => "acme",
      "id" => "job",
      "data" => %{"segments" => List.duplicate(segment, 6_250)}
    }

    # many small values: a work with a long history
    history =
      for n <- 1..20_000,
          do: %{"$am" => %{"by" => "ana", "kind" => %{"$a" => "claimed"}, "n" => n}}

    path = temp("rows.zip")
    {:ok, w} = Writer.create(path, writer_options())
    {:ok, w} = Writer.collection(w, "knowledge.claims", [job, %{"history" => history}])
    {:ok, _} = Writer.close(w)

    {:ok, package} = Reader.open(path, collections: collections())
    assert Reader.verify(package) == :ok
  end

  test "NP9 more entries than a plain zip holds are written and read with Zip64" do
    path = temp("many.zip")
    {:ok, w} = Writer.create(path, writer_options())

    w =
      Enum.reduce(1..65_600, w, fn n, w ->
        content = Integer.to_string(n)
        {:ok, w} = Writer.file(w, sha(content), [content])
        w
      end)

    {:ok, _} = Writer.close(w)

    {:ok, package} = Reader.open(path, collections: collections())
    assert map_size(package.manifest.entries) == 65_600
    assert Reader.reduce_file(package, sha("65600"), "", &(&2 <> &1)) == {:ok, "65600"}

    assert run("python3", [
             "-I",
             "-c",
             "import sys,zipfile;print(len(zipfile.ZipFile(sys.argv[1]).namelist()))",
             path
           ]) =~ "65601"
  end
end

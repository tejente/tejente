defmodule TejenteWeb.Test.PackageExample do
  @moduledoc """
  The example package of each format of the network package (NP17, ADR-161), under
  `test/fixtures/network_packages/format-N`:

    * `source/`: what the package says, as text, so that a change of it is read in a diff;
    * `package.zip`: the package packed from `source/`, the same content every time;
    * `expected.json`: the lines of each collection and the sha256 of each content;
    * `shape.json`: which tables and fields travelled in that format (NP18).

  They are made once, for a new format, from a network invented by the tests, and never again for a format a
  release has written. To make them:

      TEJENTE_PACKAGE_EXAMPLE=1 MIX_ENV=test mix test test/tejente_web/network_package_example_test.exs
  """
  alias Tejente.Knowledge.Shared.Infrastructure.PackageTables, as: KnowledgeTables
  alias Tejente.Networks.Shared.Infrastructure.PackageTables, as: NetworkTables
  alias Tejente.Shared.NetworkPackage.{Reader, Writer}

  @root Path.expand("../fixtures/network_packages", __DIR__)
  @network %{"id" => "example-studio", "name" => "Example studio"}
  @created "2027-01-01T10:00:00Z"

  def network, do: @network["id"]
  def root, do: @root
  def dir(format), do: Path.join(@root, "format-#{format}")
  def package(format), do: File.read!(Path.join(dir(format), "package.zip"))
  def expected(format), do: read(format, "expected.json")
  def shape_of(format), do: read(format, "shape.json")

  defp read(format, name), do: dir(format) |> Path.join(name) |> File.read!() |> JSON.decode!()

  @doc "What the present code lets travel: every table of both contexts and what a line of each holds."
  def shape do
    (KnowledgeTables.tables() ++ NetworkTables.tables())
    |> Map.new(fn table ->
      {table.name, shape(table)}
    end)
  end

  defp shape(%{class: :travels} = table) do
    %{
      "class" => "travels",
      "columns" => Enum.sort(table.columns),
      "carried_as" => Map.new(table.carried_as, fn {column, {field, _}} -> {column, field} end),
      "left_out" => table.left_out |> Map.keys() |> Enum.sort(),
      "redacted" =>
        Map.new(table.redacted, fn {column, pieces} ->
          {column, Enum.map(pieces, fn {path, _} -> path end)}
        end),
      "added" => table.added |> Map.keys() |> Enum.sort(),
      "order" => table.order
    }
  end

  defp shape(table), do: %{"class" => Atom.to_string(table.class)}

  @doc "The package of `source/` written at `path`."
  def pack(format, path) do
    source = Path.join(dir(format), "source")
    head = source |> Path.join("manifest.json") |> File.read!() |> JSON.decode!()
    {:ok, created_at, 0} = DateTime.from_iso8601(head["createdAt"])

    {:ok, writer} =
      Writer.create(path,
        network: %{id: head["network"]["id"], name: head["network"]["name"]},
        tejente_version: head["tejenteVersion"],
        created_at: created_at,
        format_version: format
      )

    writer =
      Enum.reduce(head["collections"], writer, fn name, writer ->
        lines =
          source
          |> Path.join("data/#{name}.jsonl")
          |> File.stream!()
          |> Stream.map(&JSON.decode!/1)

        {:ok, writer} = Writer.collection(writer, name, lines)
        writer
      end)

    writer =
      source
      |> Path.join("files/*")
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.reduce(writer, fn file, writer ->
        {:ok, writer} = Writer.file(writer, Path.basename(file), [File.read!(file)])
        writer
      end)

    writer =
      Enum.reduce(head["missing"], writer, fn absent, writer ->
        Writer.missing(writer, absent["sha256"], absent["reason"], absent["documents"])
      end)

    {:ok, _} = Writer.close(writer)
    path
  end

  @doc "Makes the example of `format` out of a package just exported from `network`."
  def capture(format, bytes, network, names) do
    source = Path.join(dir(format), "source")
    File.rm_rf!(dir(format))
    File.mkdir_p!(Path.join(source, "data"))
    File.mkdir_p!(Path.join(source, "files"))

    path = Path.join(System.tmp_dir!(), "capture-#{System.unique_integer([:positive])}.zip")
    File.write!(path, bytes)
    {:ok, package} = Reader.open(path, collections: names)
    :ok = Reader.verify(package)
    manifest = package.manifest
    collections = Enum.filter(names, &is_map_key(manifest.collections, &1))

    for name <- collections do
      {:ok, lines} = Reader.reduce_collection(package, name, [], &[invented(&1, network) | &2])
      text = lines |> Enum.reverse() |> Enum.map(&[JSON.encode!(&1), ?\n])
      File.write!(Path.join(source, "data/#{name}.jsonl"), text)
    end

    for "files/" <> sha <- Map.keys(manifest.entries) do
      {:ok, content} = Reader.reduce_file(package, sha, "", &(&2 <> &1))
      File.write!(Path.join(source, "files/#{sha}"), content)
    end

    Reader.close(package)
    File.rm!(path)

    write(Path.join(source, "manifest.json"), %{
      "network" => @network,
      "tejenteVersion" => manifest.tejente_version,
      "createdAt" => @created,
      "collections" => collections,
      "missing" => Enum.map(manifest.missing, &Map.new(&1, fn {k, v} -> {to_string(k), v} end))
    })

    pack(format, Path.join(dir(format), "package.zip"))

    write(Path.join(dir(format), "expected.json"), %{
      "collections" => counts(format, names),
      "files" => for("files/" <> sha <- Enum.sort(Map.keys(manifest.entries)), do: sha)
    })

    write(Path.join(dir(format), "shape.json"), shape())
  end

  defp counts(format, names) do
    {:ok, package} = Reader.open(Path.join(dir(format), "package.zip"), collections: names)
    Reader.close(package)
    package.manifest.collections
  end

  # the id and the addresses of the network of the tests are not kept
  defp invented(line, network) do
    line
    |> JSON.encode!()
    |> String.replace(network, @network["id"])
    |> String.replace(~r"https?://(127\.0\.0\.1|localhost)(:\d+)?", "https://erp.example.com")
    |> JSON.decode!()
  end

  defp write(path, value), do: File.write!(path, [pretty(value, ""), ?\n])

  # keys in order, so that two of them can be compared line by line
  defp pretty(%{} = map, indent) when map_size(map) > 0 do
    inner = indent <> "  "

    body =
      map
      |> Enum.sort()
      |> Enum.map(fn {k, v} -> [inner, JSON.encode!(k), ": ", pretty(v, inner)] end)
      |> Enum.intersperse(",\n")

    ["{\n", body, "\n", indent, "}"]
  end

  defp pretty(value, _indent), do: JSON.encode!(value)
end

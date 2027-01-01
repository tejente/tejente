defmodule Tejente.Shared.NetworkPackage.FormatsTest do
  # NP16, NP18 (SPRINT-183, ADR-161): a package of an earlier format is brought to the present one by a chain of
  # pure converters, through the same reader and writer, and one of a format not taken is refused.
  use ExUnit.Case, async: true

  alias Tejente.Shared.NetworkPackage.{Formats, Manifest, Reader, Writer}

  # invented formats, which live only here: 0 called the claims "knowledge.facts" and their text "saying";
  # 1 added the sheets of the areas; 2 is the "present" of these tests
  defmodule FromZero do
    @behaviour Tejente.Shared.NetworkPackage.Converter

    @impl true
    def from, do: 0

    @impl true
    def previous(names),
      do: Enum.map(names, &if(&1 == "knowledge.claims", do: "knowledge.facts", else: &1))

    @impl true
    def sources("knowledge.claims"), do: ["knowledge.facts"]
    def sources(other), do: [other]

    @impl true
    def line("knowledge.facts", _target, %{"saying" => text} = line),
      do: line |> Map.delete("saying") |> Map.put("text", text)

    def line(_source, _target, line), do: line
  end

  defmodule FromOne do
    @behaviour Tejente.Shared.NetworkPackage.Converter

    @impl true
    def from, do: 1

    @impl true
    def previous(names), do: names -- ["knowledge.sheets"]

    @impl true
    def sources("knowledge.sheets"), do: []
    def sources(other), do: [other]

    @impl true
    # a claim with no id is dropped by this one
    def line(_source, _target, %{"id" => nil}), do: nil
    def line(_source, _target, line), do: Map.put(line, "version", 2)
  end

  @now ~U[2027-01-01 10:00:00Z]
  @names ["knowledge.claims", "knowledge.sheets"]
  @converters [FromOne, FromZero]

  setup do
    dir = Path.join(System.tmp_dir!(), "formats-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp package(dir, version, collections, opts \\ []) do
    path = Path.join(dir, "in-#{version}-#{System.unique_integer([:positive])}.zip")

    {:ok, writer} =
      Writer.create(path,
        network: %{id: "acme", name: "Acme"},
        tejente_version: "0.1.0",
        created_at: @now,
        format_version: version
      )

    writer =
      Enum.reduce(collections, writer, fn {name, lines}, writer ->
        {:ok, writer} = Writer.collection(writer, name, lines)
        writer
      end)

    content = "the bytes of a document"
    sha = :sha256 |> :crypto.hash(content) |> Base.encode16(case: :lower)
    {:ok, writer} = Writer.file(writer, sha, [content])
    writer = Writer.missing(writer, String.duplicate("a", 64), "retired", ["document_1"])
    writer = if opts[:empty_file], do: empty_file(writer), else: writer
    {:ok, _} = Writer.close(writer)
    {path, sha, content}
  end

  defp empty_file(writer) do
    sha = :sha256 |> :crypto.hash("") |> Base.encode16(case: :lower)
    {:ok, writer} = Writer.file(writer, sha, [])
    writer
  end

  defp open(path, range),
    do:
      Reader.open(path,
        collections: Formats.collections(@names, @converters),
        formats: range
      )

  defp lines(package, name) do
    {:ok, read} = Reader.reduce_collection(package, name, [], &[&1 | &2])
    Enum.reverse(read)
  end

  test "NP16 each converter is applied in turn, and the result is a package like any other", %{
    dir: dir
  } do
    {path, sha, content} =
      package(
        dir,
        0,
        [
          {"knowledge.facts", [%{"id" => "c1", "saying" => "north door"}, %{"id" => nil}]}
        ],
        empty_file: true
      )

    {:ok, package} = open(path, 0..2)
    assert Reader.verify(package) == :ok

    assert {:ok, upgraded} = Formats.upgrade(package, dir, @names, @converters, to: 2)
    assert Reader.verify(upgraded) == :ok
    assert upgraded.manifest.format_version == 2
    assert upgraded.manifest.collections == %{"knowledge.claims" => 1, "knowledge.sheets" => 0}

    assert lines(upgraded, "knowledge.claims") == [
             %{"id" => "c1", "text" => "north door", "version" => 2}
           ]

    assert {:ok, ^content} = Reader.reduce_file(upgraded, sha, "", &(&2 <> &1))
    assert upgraded.manifest.missing == package.manifest.missing
    assert upgraded.manifest.network == package.manifest.network
    assert map_size(upgraded.manifest.entries) == 4
    # only the package it was given and the last one are left
    assert length(File.ls!(dir)) == 2
  end

  test "NP16 one of the present format is handed back as it is", %{dir: dir} do
    {path, _, _} = package(dir, 2, [{"knowledge.claims", []}])
    {:ok, package} = open(path, 0..2)
    assert Formats.upgrade(package, dir, @names, @converters, to: 2) == {:ok, package}
  end

  test "NP16 a newer format is refused, and one no converter reaches too", %{dir: dir} do
    {path, _, _} = package(dir, 3, [{"knowledge.claims", []}])
    assert open(path, 0..2) == {:error, {:newer_format, 3}}

    {path, _, _} = package(dir, 1, [{"knowledge.claims", []}])
    assert open(path, 2..2) == {:error, {:older_format, 1}}
    {:ok, package} = open(path, 0..2)

    assert Formats.upgrade(package, dir, @names, [FromZero], to: 2) ==
             {:error, {:older_format, 1}}
  end

  test "NP16 what a converter cannot take is refused, and what it makes keeps the limits", %{
    dir: dir
  } do
    {path, _, _} = package(dir, 0, [{"knowledge.facts", [%{"id" => "c1", "saying" => "x"}]}])
    {:ok, package} = open(path, 0..2)

    defmodule Breaks do
      def from, do: 0
      def previous(names), do: FromZero.previous(names)
      def sources(name), do: FromZero.sources(name)
      def line(_, _, line), do: Map.fetch!(line, "absent")
    end

    assert Formats.upgrade(package, dir, @names, [Breaks, FromOne], to: 2) ==
             {:error, {:not_convertible, 0}}

    {:ok, package} = open(path, 0..2)

    defmodule Grows do
      def from, do: 0
      def previous(names), do: FromZero.previous(names)
      def sources(name), do: FromZero.sources(name)
      def line(_, _, line), do: Map.put(line, "text", String.duplicate("x", 200))
    end

    assert {:error, {:line_too_long, _}} =
             Formats.upgrade(package, dir, @names, [Grows, FromOne],
               to: 2,
               limits: [max_line_bytes: 100]
             )
  end

  test "NP16 the range taken goes back to the first format a chain of converters reaches" do
    assert Formats.oldest(@converters, 2) == 0
    assert Formats.oldest([FromZero], 2) == 2
    assert Formats.oldest([], 1) == 1
    assert Formats.collections(@names, @converters) == @names ++ ["knowledge.facts"]
  end

  test "NP5 a format before the oldest taken is said as such", %{dir: _dir} do
    json =
      JSON.encode!(%{"formatVersion" => 1, "anything" => "else"})

    assert Manifest.parse(json, @names, formats: 2..3) == {:error, {:older_format, 1}}
  end

  test "NP19 every format written in the last two years is taken" do
    oldest = Formats.oldest(Formats.converters(), Tejente.Shared.NetworkPackage.format_version())
    today = Date.utc_today()

    for {version, superseded_on} <- Formats.history(),
        is_nil(superseded_on) or Date.diff(today, superseded_on) < 2 * 365 do
      assert version >= oldest, "format #{version} is still owed"
    end

    assert Enum.map(Formats.history(), &elem(&1, 0)) ==
             Enum.to_list(1..Tejente.Shared.NetworkPackage.format_version())

    # only the present one has not been superseded
    assert [{current, nil}] = Enum.filter(Formats.history(), &is_nil(elem(&1, 1)))
    assert current == Tejente.Shared.NetworkPackage.format_version()
  end
end

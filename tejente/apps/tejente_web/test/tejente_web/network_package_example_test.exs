defmodule TejenteWeb.NetworkPackageExampleTest do
  # NP16 to NP18 (SPRINT-183, ADR-161): every format this release takes has an example package, which imports
  # with its lines and contents, through its converters; and what travels cannot change without a new format.
  # On Postgres and the disk vault; real connections.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.ImportHelpers
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows
  alias Tejente.Networks.Networks.Application.ReadPackageRows
  alias Tejente.Shared.NetworkPackage
  alias Tejente.Shared.NetworkPackage.{Formats, Reader, Writer}
  alias TejenteWeb.NetworkImports
  alias TejenteWeb.Test.{AuthHelpers, PackageExample, RichWorld}

  @capture System.get_env("TEJENTE_PACKAGE_EXAMPLE")
  @current NetworkPackage.format_version()

  # format 0 never was: it is made up here to prove the chain. It called the claims "knowledge.facts" and their
  # state "status".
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
    def line("knowledge.facts", _target, %{"status" => state} = line),
      do: line |> Map.delete("status") |> Map.put("state", state)

    def line(_source, _target, line), do: line
  end

  # the same, but it loses the sheets of the areas on the way
  defmodule Loses do
    @behaviour Tejente.Shared.NetworkPackage.Converter

    @impl true
    defdelegate from, to: FromZero
    @impl true
    defdelegate previous(names), to: FromZero
    @impl true
    defdelegate sources(target), to: FromZero

    @impl true
    def line("knowledge.guide_examples", _target, _line), do: nil
    def line(source, target, line), do: FromZero.line(source, target, line)
  end

  setup_all do
    real_connections()
    exports!("example")
    use_disk_vault()
    server = start_server()
    if @capture, do: capture(server.port)
    :ok
  end

  setup do
    %{instance: AuthHelpers.create_user(["instance_admin"])}
  end

  defp names, do: EctoPackageRows.collections() ++ ReadPackageRows.collections()

  defp capture(port) do
    world = RichWorld.build(port)
    bytes = package_of(world.network, world.admin)
    PackageExample.capture(@current, bytes, world.network, names())
  end

  defp temp do
    path = Path.join(System.tmp_dir!(), "example-#{System.unique_integer([:positive])}.zip")
    on_exit(fn -> File.rm(path) end)
    path
  end

  defp content(bytes, collections \\ nil) do
    path = temp()
    File.write!(path, bytes)
    {:ok, package} = Reader.open(path, collections: collections || names())
    :ok = Reader.verify(package)
    read = for name <- collections || names(), into: %{}, do: {name, lines(package, name)}
    Reader.close(package)
    {package.manifest, read}
  end

  defp converters(list) do
    previous = Application.get_env(:tejente_web, NetworkImports, [])
    Application.put_env(:tejente_web, NetworkImports, Keyword.put(previous, :converters, list))
    on_exit(fn -> Application.put_env(:tejente_web, NetworkImports, previous) end)
  end

  describe "the shape of the formats" do
    test "NP18 what travels is what the example of this format was made with" do
      now = PackageExample.shape()
      then_ = PackageExample.shape_of(@current)

      changed =
        for name <- Enum.uniq(Map.keys(now) ++ Map.keys(then_)),
            now[name] != then_[name],
            do: {name, was: then_[name], is: now[name]}

      assert changed == [], """
      What travels in a package changed and its format is still #{@current}:
      #{Enum.map_join(changed, ", ", &elem(&1, 0))}.
      Raise it (`NetworkPackage.format_version/0`), write the converter from #{@current} and add it to
      `Formats`, and make the example of the new format (see `TejenteWeb.Test.PackageExample`).
      Do not edit the example of a format that a release has written.
      """
    end

    test "NP17 every format this release takes has its example, packed from its source" do
      converters = Formats.converters()

      for format <- Formats.oldest(converters)..@current do
        assert File.dir?(PackageExample.dir(format)), "no example of format #{format}"
        packed = File.read!(PackageExample.pack(format, temp()))
        committed = PackageExample.package(format)

        if format == @current do
          {packed_manifest, packed_lines} = content(packed)
          {manifest, lines} = content(committed)
          assert packed_manifest == manifest
          assert packed_lines == lines
          assert manifest.collections == PackageExample.expected(format)["collections"]
          assert manifest.format_version == format
        end
      end
    end

    test "NP17 the example holds no address but of example.com and is small" do
      for file <- Path.wildcard(Path.join(PackageExample.root(), "**/source/**")),
          File.regular?(file) do
        text = File.read!(file)

        for [address] <- Regex.scan(~r/[\w.+'-]+@[\w-]+\.[\w.-]+/, text) do
          assert String.ends_with?(address, "@example.com"), "#{address} in #{file}"
        end

        refute text =~ "127.0.0.1"
        refute text =~ "/Users/"
      end

      assert byte_size(PackageExample.package(@current)) < 1_000_000
    end
  end

  # The present names of what an example of `format` says it holds: each collection of now is the sum of those
  # it is made from, and none with lines may be made into nothing.
  defp present(counts, converters, format) do
    chain = converters |> Enum.filter(&(&1.from() >= format)) |> Enum.sort_by(& &1.from())

    Enum.reduce(chain, counts, fn converter, counts ->
      of_next =
        converters
        |> Enum.filter(&(&1.from() > converter.from()))
        |> Enum.sort_by(& &1.from(), :desc)
        |> Enum.reduce(names(), & &1.previous(&2))

      used = Enum.flat_map(of_next, &converter.sources/1)
      assert for({name, n} <- counts, n > 0, name not in used, do: name) == []

      Map.new(of_next, fn name ->
        {name, converter.sources(name) |> Enum.map(&Map.get(counts, &1, 0)) |> Enum.sum()}
      end)
    end)
  end

  # Imports the example of every format these converters reach, from the folder `dir` gives for each, and
  # checks that what arrived is what its `expected.json` says.
  defp assert_formats_import(ctx, converters, dir) do
    converters(converters)

    for format <- Formats.oldest(converters)..@current do
      bytes = File.read!(Path.join(dir.(format), "package.zip"))
      expected = dir.(format) |> Path.join("expected.json") |> File.read!() |> JSON.decode!()

      copy = unique("example-copy")
      job = queued(ctx.instance.actor, bytes, copy)
      run()
      job = job!(ctx.instance.actor, job)
      assert {job.state, job.failure, job.detail} == {:done, nil, nil}, "format #{format}"

      again = AuthHelpers.create_user()
      add_member(copy, again, "copy-admin", [], true)
      exported = opened!(package_of(copy, again))

      assert for("files/" <> sha <- Enum.sort(Map.keys(exported.manifest.entries)), do: sha) ==
               expected["files"],
             "files of format #{format}"

      counts = present(expected["collections"], converters, format)

      assert_counts(exported, counts, format)

      if format == @current, do: assert_same(opened!(bytes), exported, copy)
    end
  end

  # of the present format, line by line, and every line of a content says the same things about it
  defp assert_same(original, exported, copy) do
    assert differences(original, PackageExample.network(), exported, copy, "copy-admin") == []
    assert file_fields(exported) == file_fields(original)
  end

  defp file_fields(package) do
    package
    |> lines("knowledge.files")
    |> Enum.flat_map(&Map.keys/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # the instance writes its own log, and the account that exported the copy is not of the package
  defp assert_counts(exported, counts, format) do
    for name <- names(), name != "networks.admin_log" do
      arrived = exported |> lines(name) |> Enum.reject(&(&1["actor_id"] == "copy-admin"))
      assert length(arrived) == Map.get(counts, name, 0), "#{name} of format #{format}"
    end
  end

  # format 0 as it would be kept in the repo: its package and what it holds, in its own names
  defp format_zero_dir do
    dir = Path.join(System.tmp_dir!(), "format-0-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    File.write!(Path.join(dir, "package.zip"), format_zero())

    expected = PackageExample.expected(@current)
    {claims, collections} = Map.pop!(expected["collections"], "knowledge.claims")
    old = %{expected | "collections" => Map.put(collections, "knowledge.facts", claims)}
    File.write!(Path.join(dir, "expected.json"), JSON.encode!(old))
    dir
  end

  defp dirs do
    zero = format_zero_dir()
    fn format -> if format == 0, do: zero, else: PackageExample.dir(format) end
  end

  test "NP17 the example of each format this release takes imports with its lines and contents",
       ctx do
    assert_formats_import(ctx, Formats.converters(), &PackageExample.dir/1)
  end

  test "NP16 an earlier format imports through its converter, with the same", ctx do
    assert_formats_import(ctx, [FromZero], dirs())
  end

  test "NP17 a converter that loses lines turns the check of the examples red", ctx do
    assert_raise ExUnit.AssertionError, ~r/knowledge.guide_examples of format 0/, fn ->
      assert_formats_import(ctx, [Loses], dirs())
    end
  end

  test "NP16 without its converter an earlier format is not taken, nor a newer one", ctx do
    converters([])

    for {bytes, failure} <- [
          {format_zero(), "invalid_package"},
          {rewritten(@current + 1, & &1, & &1), "newer_format"}
        ] do
      copy = unique("refused")
      job = queued(ctx.instance.actor, bytes, copy)
      run()
      job = job!(ctx.instance.actor, job)
      assert {job.state, job.failure} == {:failed, failure}
      assert left(copy) == []
    end
  end

  defp format_zero do
    rewritten(
      0,
      &if(&1 == "knowledge.claims", do: "knowledge.facts", else: &1),
      fn
        %{"state" => state} = line -> line |> Map.delete("state") |> Map.put("status", state)
        line -> line
      end
    )
  end

  # the example of the present format written as another one
  defp rewritten(version, rename, change) do
    {manifest, collections} = content(PackageExample.package(@current))
    path = temp()

    {:ok, writer} =
      Writer.create(path,
        network: manifest.network,
        tejente_version: manifest.tejente_version,
        created_at: manifest.created_at,
        format_version: version
      )

    writer =
      Enum.reduce(names(), writer, fn name, writer ->
        lines = collections[name]
        lines = if name == "knowledge.claims", do: Enum.map(lines, change), else: lines
        {:ok, writer} = Writer.collection(writer, rename.(name), lines)
        writer
      end)

    source = opened!(PackageExample.package(@current))

    writer =
      for "files/" <> sha <- Map.keys(manifest.entries), reduce: writer do
        writer ->
          {:ok, content} = Reader.reduce_file(source, sha, "", &(&2 <> &1))
          {:ok, writer} = Writer.file(writer, sha, [content])
          writer
      end

    writer =
      Enum.reduce(
        manifest.missing,
        writer,
        &Writer.missing(&2, &1.sha256, &1.reason, &1.documents)
      )

    {:ok, _} = Writer.close(writer)
    File.read!(path)
  end
end

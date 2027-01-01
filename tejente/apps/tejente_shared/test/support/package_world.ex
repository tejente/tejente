defmodule Tejente.Shared.Test.PackageWorld do
  @moduledoc """
  Packages for the tests of the network package: a good one written by the writer, and zips built byte by byte,
  so that a test can lie in any field of a header.
  """
  alias Tejente.Shared.NetworkPackage.Writer

  @collections ["knowledge.claims", "networks.roles"]

  def collections, do: @collections

  def network, do: %{id: "acme", name: "Acme Ñandú"}

  def writer_options(extra \\ []),
    do:
      [network: network(), tejente_version: "0.14.0", created_at: ~U[2027-01-01 10:00:00Z]] ++
        extra

  def sha(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  def temp(name) do
    dir = Path.join(System.tmp_dir!(), "tejente-package-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(dir) end)
    Path.join(dir, name)
  end

  @doc "How many handles this machine holds open on the file at `path`."
  def open_handles(path) do
    inode = File.stat!(path).inode

    Enum.count(File.ls!("/dev/fd"), fn fd ->
      match?({:ok, %{inode: ^inode}}, File.stat("/dev/fd/" <> fd))
    end)
  end

  @doc "A zip with one line of claims and a manifest that lists it, both deflated."
  def zip_of_line(line, manifest_extra \\ "") do
    path = "data/knowledge.claims.jsonl"

    manifest =
      JSON.encode!(%{
        "formatVersion" => 1,
        "tejenteVersion" => "0.14.0",
        "network" => %{"id" => "acme", "name" => "Acme"},
        "createdAt" => "2027-01-01T10:00:00Z",
        "collections" => %{"knowledge.claims" => 1},
        "entries" => [%{"path" => path, "size" => byte_size(line), "sha256" => sha(line)}]
      })

    manifest =
      if manifest_extra == "",
        do: manifest,
        else: binary_part(manifest, 0, byte_size(manifest) - 1) <> "," <> manifest_extra <> "}"

    zip([{path, line, method: :deflate}, {"manifest.json", manifest, method: :deflate}])
  end

  @doc "A package with two collections and one file."
  def good_package(options \\ []) do
    path = temp("network.zip")
    {:ok, writer} = Writer.create(path, writer_options(options))

    rows = [%{"id" => "c1", "text" => "uno"}, %{"id" => "c2", "text" => "dos\ncon salto"}]
    {:ok, writer} = Writer.collection(writer, "knowledge.claims", rows)
    {:ok, writer} = Writer.collection(writer, "networks.roles", [])
    {:ok, writer} = Writer.file(writer, sha("hello file"), ["hello ", "file"])
    {:ok, _manifest} = Writer.close(writer)
    path
  end

  @doc "The entries of a good package as `{name, content}`, manifest included and listing the others."
  def entries(extra \\ [], manifest_changes \\ %{}) do
    data =
      [
        {"data/knowledge.claims.jsonl", ~s({"id":"c1"}\n)},
        {"files/" <> sha("abc"), "abc"}
      ] ++ extra

    manifest =
      Map.merge(
        %{
          "formatVersion" => 1,
          "tejenteVersion" => "0.14.0",
          "network" => %{"id" => "acme", "name" => "Acme"},
          "createdAt" => "2027-01-01T10:00:00Z",
          "collections" => %{"knowledge.claims" => 1},
          "entries" =>
            for(
              {name, content} <- data,
              do: %{"path" => name, "size" => byte_size(content), "sha256" => sha(content)}
            )
        },
        manifest_changes
      )

    data ++ [{"manifest.json", JSON.encode!(manifest)}]
  end

  @doc """
  A zip of `entries` written to a file. An entry is `{name, content}` or `{name, content, options}`:
  `method` (`:stored` or `:deflate`), `flags`, `external` (attributes of the central header), `declared` (the
  size both headers state), `crc`, `local_name`, `local_declared`. Options of the zip: `comment`, `prefix`.
  """
  def zip(entries, options \\ []) do
    prefix = Keyword.get(options, :prefix, "")

    {body, central, offset} =
      Enum.reduce(entries, {[], [], byte_size(prefix)}, fn entry, {body, central, offset} ->
        {local, header} = record(entry, offset)
        {[body, local], [central, header], offset + IO.iodata_length(local)}
      end)

    size = IO.iodata_length(central)
    count = length(entries)
    comment = Keyword.get(options, :comment, "")

    eocd =
      <<0x06054B50::little-32, 0::little-16, 0::little-16, count::little-16, count::little-16,
        size::little-32, offset::little-32, byte_size(comment)::little-16, comment::binary>>

    path = temp("crafted.zip")
    File.write!(path, [prefix, body, central, eocd])
    path
  end

  defp record({name, content}, offset), do: record({name, content, []}, offset)

  defp record({name, content, options}, offset) do
    method = Keyword.get(options, :method, :stored)
    # `data` replaces the bytes of the entry, whatever `content` the headers describe
    data =
      Keyword.get_lazy(options, :data, fn ->
        if method == :deflate, do: deflate(content), else: content
      end)

    code = if method == :deflate, do: 8, else: Keyword.get(options, :method_code, 0)
    flags = Keyword.get(options, :flags, 0)
    crc = Keyword.get(options, :crc, :erlang.crc32(content))
    declared = Keyword.get(options, :declared, byte_size(content))
    local_declared = Keyword.get(options, :local_declared, declared)
    local_name = Keyword.get(options, :local_name, name)
    external = Keyword.get(options, :external, 0o100644 * 0x10000)

    local =
      <<0x04034B50::little-32, 20::little-16, flags::little-16, code::little-16, 0::little-32,
        crc::little-32, byte_size(data)::little-32, local_declared::little-32,
        byte_size(local_name)::little-16, 0::little-16, local_name::binary, data::binary>>

    central =
      <<0x02014B50::little-32, 0x0314::little-16, 20::little-16, flags::little-16,
        code::little-16, 0::little-32, crc::little-32, byte_size(data)::little-32,
        declared::little-32, byte_size(name)::little-16, 0::little-16, 0::little-16, 0::little-16,
        0::little-16, external::little-32, offset::little-32, name::binary>>

    {local, central}
  end

  def deflate(content, flush \\ :finish) do
    z = :zlib.open()
    :ok = :zlib.deflateInit(z, :default, :deflated, -15, 8, :default)
    data = IO.iodata_to_binary(:zlib.deflate(z, content, flush))
    :zlib.close(z)
    data
  end
end

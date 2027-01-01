defmodule Tejente.Shared.NetworkPackage.Writer do
  @moduledoc """
  Writes a package a piece at a time (NP7, NP8): `create/2`, then `collection/3` and `file/3` as often as
  needed, then `close/1`, which writes the manifest and the directory of the zip. No entry is held in memory.
  Lines are deflated, files stored as they are, and every entry says its sizes with Zip64, so that it opens
  with any zip tool.

  The writer belongs to the process that created it. After an error the entry it was on is not in the package:
  the writer passed in can go on, or `abort/1` removes the file. It refuses what `Reader` would refuse.
  """
  import Bitwise

  alias Tejente.Shared.NetworkPackage
  alias Tejente.Shared.NetworkPackage.{Json, Manifest}

  defstruct [
    :io,
    :path,
    :network,
    :tejente_version,
    :created_at,
    :format_version,
    :limits,
    :write,
    missing: [],
    offset: 0,
    total: 0,
    records: [],
    names: MapSet.new(),
    collections: %{},
    entries: %{}
  ]

  @type t :: %__MODULE__{}

  @max32 0xFFFFFFFF
  @max16 0xFFFF
  @chunk 65_536
  # a regular file with rw-r--r--, as unix writes it
  @attributes 0o100644 * 0x10000

  @doc """
  Options: `network` (`%{id:, name:}`), `tejente_version`, `created_at`, `format_version` (the present one; only
  what brings a package of an earlier format forward gives another), `limits` and `write` (a
  `fn io, data -> :ok | {:error, reason}`, what the file is written with: tests make the disk fill up). A file
  at `path` is replaced; the new one is readable by its user only, as it holds content and e-mails. A disk that
  cannot take a write is `{:error, {:unwritable, reason}}` (NP15): `abort/1` then removes what there is.
  """
  @spec create(Path.t(), keyword()) :: {:ok, t()} | {:error, NetworkPackage.refusal()}
  def create(path, options) do
    network = Keyword.fetch!(options, :network)
    tejente_version = Keyword.fetch!(options, :tejente_version)

    with :ok <- said(tejente_version, "tejenteVersion"),
         :ok <- said(network.id, "network.id"),
         :ok <- said(network.name, "network.name"),
         {:ok, io} <- private(path) do
      {:ok,
       %__MODULE__{
         io: io,
         path: path,
         network: network,
         tejente_version: tejente_version,
         created_at: Keyword.fetch!(options, :created_at),
         format_version: Keyword.get(options, :format_version, NetworkPackage.format_version()),
         limits: NetworkPackage.limits(Keyword.get(options, :limits, [])),
         write: Keyword.get(options, :write, &:file.write/2)
       }}
    end
  end

  # what the manifest says has to be text, or the reader refuses it
  defp said(value, field) do
    if is_binary(value) and value != "" and String.valid?(value),
      do: :ok,
      else: {:error, {:bad_manifest, field}}
  end

  # A new empty file nobody else may read, before anything is written in it. What was there goes first:
  # nothing of it is kept, and a link left in its place is not followed.
  defp private(path) do
    _ = File.rm(path)

    with {:ok, io} <- :file.open(path, [:raw, :binary, :read, :write, :exclusive]),
         :ok <- File.chmod(path, 0o600) do
      {:ok, io}
    else
      {:error, reason} -> {:error, {:unwritable, reason}}
    end
  end

  @doc "The lines of `collection`: each of `rows` (a map JSON can say) becomes one."
  @spec collection(t(), String.t(), Enumerable.t()) ::
          {:ok, t()} | {:error, NetworkPackage.refusal()}
  def collection(%__MODULE__{} = writer, collection, rows) do
    name = NetworkPackage.collection_path(collection)

    with {:collection, ^collection} <- NetworkPackage.kind(name),
         {:ok, writer, count} <- add(writer, name, :deflate, rows, &line(&1, name, writer.limits)) do
      {:ok, %{writer | collections: Map.put(writer.collections, collection, count)}}
    else
      {:error, refusal} -> {:error, refusal}
      _ -> {:error, {:bad_name, name}}
    end
  end

  @doc """
  The file whose sha256 (hex) is `sha256`, from its pieces. The same content is kept once: a second call
  changes nothing and does not read the pieces.
  """
  @spec file(t(), String.t(), Enumerable.t()) :: {:ok, t()} | {:error, NetworkPackage.refusal()}
  def file(%__MODULE__{} = writer, sha256, chunks) do
    name = NetworkPackage.file_path(sha256)

    cond do
      not NetworkPackage.sha256?(sha256) -> {:error, {:bad_name, name}}
      MapSet.member?(writer.names, name) -> {:ok, writer}
      true -> with {:ok, writer, _} <- add(writer, name, :stored, chunks, & &1), do: {:ok, writer}
    end
  end

  @doc "Notes that the network refers to a content the package does not hold, and why (NP14)."
  @spec missing(t(), String.t(), String.t(), [String.t()]) :: t()
  def missing(%__MODULE__{} = writer, sha256, reason, documents),
    do: %{
      writer
      | missing: [%{sha256: sha256, reason: reason, documents: documents} | writer.missing]
    }

  @doc "Writes the manifest and the directory, and closes the file."
  @spec close(t()) :: {:ok, Manifest.t()} | {:error, NetworkPackage.refusal()}
  def close(%__MODULE__{} = writer) do
    manifest = %Manifest{
      format_version: writer.format_version,
      tejente_version: writer.tejente_version,
      network: writer.network,
      created_at: writer.created_at,
      collections: writer.collections,
      entries: writer.entries,
      missing: Enum.reverse(writer.missing)
    }

    text = Manifest.encode(manifest)
    name = NetworkPackage.manifest_path()

    with :ok <- within(byte_size(text), writer.limits.max_manifest_bytes, :entry_too_large, name),
         entries = MapSet.size(writer.names) + 1,
         values = NetworkPackage.manifest_values(writer.limits, entries),
         :ok <- simple(text, values, name, writer.limits),
         {:ok, writer, _} <- add(writer, name, :deflate, [text], & &1),
         :ok <- write_directory(writer),
         :ok <- :file.close(writer.io) do
      {:ok, manifest}
    else
      {:error, {_, _} = refusal} -> {:error, refusal}
      {:error, reason} -> {:error, {:unwritable, reason}}
    end
  catch
    {:refused, refusal} -> {:error, refusal}
  end

  @doc "Closes and removes the file."
  @spec abort(t()) :: :ok
  def abort(%__MODULE__{io: io, path: path}) do
    _ = :file.close(io)
    _ = File.rm(path)
    :ok
  end

  defp line(row, name, limits) do
    text = encoded(row, name)

    with :ok <- within(byte_size(text), limits.max_line_bytes, :line_too_long, name),
         :ok <- simple(text, limits.max_line_values, name, limits) do
      [text, ?\n]
    else
      {:error, refusal} -> throw({:refused, refusal})
    end
  end

  # A line is a JSON object: a struct may be a map and still be written as text.
  defp encoded(row, name) do
    case row |> JSON.encode_to_iodata!() |> IO.iodata_to_binary() do
      "{" <> _ = text -> text
      _ -> throw({:refused, {:bad_line, name}})
    end
  rescue
    _ in [Protocol.UndefinedError, ErlangError, ArgumentError] ->
      throw({:refused, {:bad_line, name}})
  end

  defp simple(text, max_values, name, limits) do
    with {:error, reason} <- Json.check(text, max_values, limits),
         do: {:error, {reason, name}}
  end

  defp add(writer, name, method, items, to_bytes) do
    count = MapSet.size(writer.names)
    # the manifest is an entry too, and the last one
    after_it = if name == NetworkPackage.manifest_path(), do: 0, else: 1

    cond do
      MapSet.member?(writer.names, name) ->
        {:error, {:duplicate_entry, name}}

      count + 1 + after_it > writer.limits.max_entries ->
        {:error, {:too_many_entries, name}}

      true ->
        write_entry(writer, name, method, items, to_bytes)
    end
  end

  # The local header goes first with no sizes, and is written again once they are known.
  defp write_entry(%{io: io, offset: offset} = writer, name, method, items, to_bytes) do
    start = offset + byte_size(local_header(writer, name, method, 0, 0, 0))
    {:ok, ^offset} = :file.position(io, offset)
    put(writer, local_header(writer, name, method, 0, 0, 0))

    {size, crc, sha, count} = stream(writer, name, method, items, to_bytes)
    {:ok, stop} = :file.position(io, :cur)
    {method, stop} = readable(writer, method, start, stop, size)
    compressed = stop - start

    with :ok <- matching(name, sha) do
      done(:file.pwrite(io, offset, local_header(writer, name, method, crc, compressed, size)))

      record = %{
        name: name,
        method: method,
        crc: crc,
        compressed: compressed,
        size: size,
        offset: offset
      }

      entries =
        if name == NetworkPackage.manifest_path(),
          do: writer.entries,
          else: Map.put(writer.entries, name, %{size: size, sha256: sha})

      writer = %{
        writer
        | offset: stop,
          total: writer.total + size,
          records: [record | writer.records],
          names: MapSet.put(writer.names, name),
          entries: entries
      }

      {:ok, writer, count}
    end
  catch
    {:refused, refusal} -> {:error, refusal}
  end

  defp matching("files/" <> expected = name, sha) when expected != sha,
    do: {:error, {:hash_mismatch, name}}

  defp matching(_name, _sha), do: :ok

  # Returns the size, the CRC, the sha256 and the number of items.
  defp stream(writer, name, method, items, to_bytes) do
    z = if method == :deflate, do: deflater()

    try do
      {size, crc, hash, count} =
        Enum.reduce(items, {0, 0, :crypto.hash_init(:sha256), 0}, fn item,
                                                                     {size, crc, hash, count} ->
          bytes = to_bytes.(item)
          size = size + IO.iodata_length(bytes)
          bounded(writer, name, size)
          out(writer, z, bytes)
          {size, :erlang.crc32(crc, bytes), :crypto.hash_update(hash, bytes), count + 1}
        end)

      if z, do: put(writer, :zlib.deflate(z, [], :finish))

      {size, crc, hash |> :crypto.hash_final() |> Base.encode16(case: :lower), count}
    after
      if z, do: :zlib.close(z)
    end
  end

  defp bounded(%{limits: limits, total: total}, name, size) do
    cond do
      size > limits.max_entry_bytes -> throw({:refused, {:entry_too_large, name}})
      total + size > limits.max_total_bytes -> throw({:refused, {:package_too_large, name}})
      true -> :ok
    end
  end

  defp within(size, limit, reason, name),
    do: if(size > limit, do: {:error, {reason, name}}, else: :ok)

  defp deflater do
    z = :zlib.open()
    :ok = :zlib.deflateInit(z, :default, :deflated, -15, 8, :default)
    z
  end

  defp out(writer, nil, bytes), do: put(writer, bytes)
  defp out(writer, z, bytes), do: put(writer, :zlib.deflate(z, bytes))

  defp put(writer, bytes), do: done(writer.write.(writer.io, bytes))

  defp done(:ok), do: :ok
  defp done({:error, reason}), do: throw({:refused, {:unwritable, reason}})

  # A reader refuses an entry that expands too much, so one that would is written again as it is. The floor is
  # low enough for all the entries below it to stay, together, under the floor of the whole package: so what is
  # written never expands more than a reader takes.
  defp readable(%{limits: limits} = writer, :deflate, start, stop, size) do
    floor = min(limits.ratio_floor_bytes, div(limits.total_ratio_floor_bytes, limits.max_entries))

    if size > floor and size > limits.max_ratio * (stop - start),
      do: {:stored, store(writer, start, stop)},
      else: {:deflate, stop}
  end

  defp readable(_writer, method, _start, stop, _size), do: {method, stop}

  defp store(%{io: io, path: path} = writer, start, stop) do
    spool = path <> ".spool"
    # always a new file: what an earlier run left there is never copied in
    {:ok, out} = private(spool)

    try do
      z = :zlib.open()
      :ok = :zlib.inflateInit(z, -15)
      inflate_region(io, z, start, stop, %{writer | io: out})
      :zlib.close(z)

      {:ok, 0} = :file.position(out, 0)
      {:ok, ^start} = :file.position(io, start)

      case :file.copy(out, io) do
        {:ok, copied} -> start + copied
        {:error, reason} -> done({:error, reason})
      end
    after
      :file.close(out)
      File.rm(spool)
    end
  end

  defp inflate_region(_io, _z, stop, stop, _out), do: :ok

  defp inflate_region(io, z, at, stop, out) do
    {:ok, chunk} = :file.pread(io, at, min(@chunk, stop - at))
    drain(z, :zlib.safeInflate(z, chunk), out)
    inflate_region(io, z, at + byte_size(chunk), stop, out)
  end

  defp drain(_z, {:finished, output}, out), do: put(out, output)

  defp drain(z, {:continue, output}, out) do
    put(out, output)
    drain(z, :zlib.safeInflate(z, []), out)
  end

  defp local_header(writer, name, method, crc, compressed, size) do
    {time, date} = dos(writer.created_at)

    <<0x04034B50::little-32, 45::little-16, 0::little-16, code(method)::little-16,
      time::little-16, date::little-16, crc::little-32, @max32::little-32, @max32::little-32,
      byte_size(name)::little-16, 20::little-16, name::binary, 1::little-16, 16::little-16,
      size::little-64, compressed::little-64>>
  end

  defp central_header(writer, record) do
    {time, date} = dos(writer.created_at)

    # the Zip64 field holds, in this order, only what does not fit in the header
    big = for value <- [record.size, record.compressed, record.offset], value >= @max32, do: value

    extra =
      if big == [],
        do: <<>>,
        else:
          IO.iodata_to_binary([
            <<1::little-16, 8 * length(big)::little-16>>,
            Enum.map(big, &<<&1::little-64>>)
          ])

    <<0x02014B50::little-32, 0x032D::little-16, 45::little-16, 0::little-16,
      code(record.method)::little-16, time::little-16, date::little-16, record.crc::little-32,
      min(record.compressed, @max32)::little-32, min(record.size, @max32)::little-32,
      byte_size(record.name)::little-16, byte_size(extra)::little-16, 0::little-16, 0::little-16,
      0::little-16, @attributes::little-32, min(record.offset, @max32)::little-32,
      record.name::binary, extra::binary>>
  end

  defp write_directory(%{io: io, offset: offset} = writer) do
    {:ok, ^offset} = :file.position(io, offset)
    headers = writer.records |> Enum.reverse() |> Enum.map(&central_header(writer, &1))
    put(writer, headers)
    size = IO.iodata_length(headers)
    count = length(writer.records)
    put(writer, ending(count, size, offset))
    # what a failed entry left behind
    :ok = :file.truncate(io)
    :file.sync(io)
  end

  defp ending(count, size, offset) do
    zip64 =
      if count >= @max16 or size >= @max32 or offset >= @max32 do
        <<0x06064B50::little-32, 44::little-64, 45::little-16, 45::little-16, 0::little-32,
          0::little-32, count::little-64, count::little-64, size::little-64, offset::little-64,
          0x07064B50::little-32, 0::little-32, offset + size::little-64, 1::little-32>>
      else
        <<>>
      end

    [
      zip64,
      <<0x06054B50::little-32, 0::little-16, 0::little-16, min(count, @max16)::little-16,
        min(count, @max16)::little-16, min(size, @max32)::little-32,
        min(offset, @max32)::little-32, 0::little-16>>
    ]
  end

  defp code(:stored), do: 0
  defp code(:deflate), do: 8

  defp dos(%DateTime{year: year} = at) do
    year = year |> max(1980) |> min(2107)

    {at.hour <<< 11 ||| at.minute <<< 5 ||| div(at.second, 2),
     (year - 1980) <<< 9 ||| at.month <<< 5 ||| at.day}
  end
end

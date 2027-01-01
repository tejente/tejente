defmodule Tejente.Shared.NetworkPackage.Reader do
  @moduledoc """
  Reads a package, which is hostile input (NP6, NP10 to NP13). Nothing is ever written to a path taken from it.

  `open/2` checks the directory of the zip and the manifest; `verify/1` then reads every entry and checks its
  size, CRC, sha256, lines and counts without keeping it. `reduce_collection/4` and `reduce_file/4` hand an
  entry over a piece at a time, and check it as they go: their answer says whether what they handed over was
  the entry, so an import verifies first, or undoes what it did when they refuse. The reader belongs to the
  process that opened it.
  """
  alias Tejente.Shared.NetworkPackage
  alias Tejente.Shared.NetworkPackage.{Json, Manifest, Zip}

  @enforce_keys [:io, :entries, :limits]
  defstruct [:io, :entries, :limits, :manifest]

  @type t :: %__MODULE__{}
  @type refusal :: NetworkPackage.refusal()

  @chunk 65_536

  @doc """
  Options: `collections`, the names the caller knows (required), `limits`, and `formats`, the range of formats
  taken (the present one only).
  """
  @spec open(Path.t(), keyword()) :: {:ok, t()} | {:error, refusal()}
  def open(path, options) do
    collections = Keyword.fetch!(options, :collections)
    limits = NetworkPackage.limits(Keyword.get(options, :limits, []))
    format = NetworkPackage.format_version()
    known = {collections, Keyword.get(options, :formats, format..format)}

    with {:ok, %{type: :regular, size: size}} <- File.stat(path),
         {:ok, io} <- :file.open(path, [:raw, :binary, :read]) do
      load_or_close(io, size, known, limits)
    else
      {:ok, _} -> {:error, {:unreadable, :not_a_file}}
      {:error, reason} -> {:error, {:unreadable, reason}}
    end
  end

  # The file stays open only in a package that is handed over, whatever went wrong.
  defp load_or_close(io, size, known, limits) do
    load(io, size, known, limits)
  catch
    kind, reason ->
      :file.close(io)
      :erlang.raise(kind, reason, __STACKTRACE__)
  else
    {:ok, package} ->
      {:ok, package}

    {:error, refusal} ->
      :file.close(io)
      {:error, refusal}
  end

  @spec close(t()) :: :ok
  def close(%__MODULE__{io: io}) do
    _ = :file.close(io)
    :ok
  end

  @doc "Reads every entry and checks it."
  @spec verify(t()) :: :ok | {:error, refusal()}
  def verify(%__MODULE__{manifest: manifest} = package) do
    manifest.entries
    |> Map.keys()
    |> Enum.sort()
    |> Enum.reduce_while(:ok, fn path, :ok ->
      case verify_entry(package, NetworkPackage.kind(path)) do
        {:ok, _} -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp verify_entry(package, {:collection, name}),
    do: reduce_collection(package, name, nil, fn _, acc -> acc end)

  defp verify_entry(package, {:file, sha}),
    do: reduce_file(package, sha, nil, fn _, acc -> acc end)

  @doc "Calls `fun` with each line of `collection`, decoded, in order."
  @spec reduce_collection(t(), String.t(), acc, (map(), acc -> acc)) ::
          {:ok, acc} | {:error, refusal()}
        when acc: term()
  def reduce_collection(%__MODULE__{} = package, collection, acc, fun) do
    path = NetworkPackage.collection_path(collection)
    rules = %{path: path, limits: package.limits, fun: fun}

    with {:ok, count} <- fetch(package.manifest.collections, collection, path),
         {:ok, {[], 0, acc, ^count}} <-
           checked(package, path, {[], 0, acc, 0}, &lines(&1, &2, rules)) do
      {:ok, acc}
    else
      {:ok, {[], 0, _, _}} -> {:error, {:count_mismatch, path}}
      # a last line with no end
      {:ok, _} -> {:error, {:bad_line, path}}
      error -> error
    end
  end

  @doc "Calls `fun` with each piece of the file of that sha256, in order."
  @spec reduce_file(t(), String.t(), acc, (binary(), acc -> acc)) ::
          {:ok, acc} | {:error, refusal()}
        when acc: term()
  def reduce_file(%__MODULE__{} = package, sha256, acc, fun) do
    checked(package, NetworkPackage.file_path(sha256), acc, fn chunk, acc ->
      {:cont, fun.(chunk, acc)}
    end)
  end

  defp fetch(map, key, path) do
    case Map.fetch(map, key) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, {:missing_entry, path}}
    end
  end

  # The line being read is the pieces of it so far, newest first, and their length.
  defp lines(chunk, state, rules) do
    [first | rest] = :binary.split(chunk, "\n", [:global])
    split(first, rest, state, rules)
  end

  # `piece` goes on the current line; each of `rest` starts a new one, so `piece` ended its line if any is left.
  defp split(piece, rest, {parts, length, acc, count}, rules) do
    length = length + byte_size(piece)
    parts = if piece == "", do: parts, else: [piece | parts]

    cond do
      length > rules.limits.max_line_bytes -> {:error, {:line_too_long, rules.path}}
      rest == [] -> {:cont, {parts, length, acc, count}}
      true -> ended(parts, rest, acc, count, rules)
    end
  end

  defp ended(parts, [next | rest], acc, count, rules) do
    text = parts |> Enum.reverse() |> IO.iodata_to_binary()

    case Json.decode(text, rules.limits.max_line_values, rules.limits) do
      {:ok, %{} = row} -> split(next, rest, {[], 0, rules.fun.(row, acc), count + 1}, rules)
      {:error, :too_complex} -> {:error, {:too_complex, rules.path}}
      _ -> {:error, {:bad_line, rules.path}}
    end
  end

  defp load(io, size, {collections, formats}, limits) do
    with {:ok, entries} <- Zip.entries(io, size, limits),
         package = %__MODULE__{io: io, entries: entries, limits: limits},
         {:ok, text} <- manifest_text(package),
         {:ok, manifest} <-
           Manifest.parse(text, collections,
             limits: for_entries(limits, entries),
             formats: formats
           ),
         :ok <- same_entries(entries, manifest) do
      {:ok, %{package | manifest: manifest}}
    end
  end

  # A manifest says seven values for each entry and two for each collection, so a small package is not given
  # the room of a large one.
  defp for_entries(limits, entries),
    do: %{
      limits
      | max_manifest_values: NetworkPackage.manifest_values(limits, map_size(entries))
    }

  defp manifest_text(%{entries: entries} = package) do
    path = NetworkPackage.manifest_path()

    with {:ok, entry} <- fetch(entries, path, path),
         {:ok, {pieces, _sha}} <- inflate(package, entry, [], &{:cont, [&2, &1]}) do
      {:ok, IO.iodata_to_binary(pieces)}
    end
  end

  defp same_entries(entries, manifest) do
    names = Map.keys(entries) -- [NetworkPackage.manifest_path()]
    listed = Map.keys(manifest.entries)

    cond do
      extra = List.first(Enum.sort(names -- listed)) ->
        {:error, {:unexpected_entry, extra}}

      missing = List.first(Enum.sort(listed -- names)) ->
        {:error, {:missing_entry, missing}}

      true ->
        case Enum.find(manifest.entries, fn {path, e} -> entries[path].size != e.size end) do
          nil -> :ok
          {path, _} -> {:error, {:size_mismatch, path}}
        end
    end
  end

  defp checked(%{manifest: manifest} = package, path, acc, fun) do
    with {:ok, listed} <- fetch(manifest.entries, path, path),
         {:ok, {acc, sha}} <- inflate(package, package.entries[path], acc, fun),
         true <- sha == listed.sha256 do
      {:ok, acc}
    else
      false -> {:error, {:hash_mismatch, path}}
      error -> error
    end
  end

  # Hands the content of an entry to `fun` and answers what it kept with the sha256 of the content. No more
  # than the declared size is ever taken out.
  defp inflate(%{io: io}, entry, acc, fun) do
    z = if entry.method == :deflate, do: :zlib.open()

    try do
      # `:error` refuses bytes after the end of the stream; `ended/2` asks that it has one
      if z, do: :ok = :zlib.inflateInit(z, -15, :error)

      state = %{size: 0, crc: 0, hash: :crypto.hash_init(:sha256), acc: acc}

      with {:ok, state} <- chunks(io, z, entry, entry.data, entry.compressed, state, fun),
           :ok <- complete(state, entry),
           :ok <- ended(z, entry) do
        sha = state.hash |> :crypto.hash_final() |> Base.encode16(case: :lower)
        {:ok, {state.acc, sha}}
      end
    after
      if z, do: :zlib.close(z)
    end
  end

  defp complete(%{size: size}, %{size: declared, name: name}) when size != declared,
    do: {:error, {:size_mismatch, name}}

  defp complete(%{crc: crc}, %{crc: declared, name: name}),
    do: if(crc == declared, do: :ok, else: {:error, {:corrupt, name}})

  # Ending the inflation fails unless the final block of the stream was read.
  defp ended(nil, _entry), do: :ok

  defp ended(z, entry) do
    :zlib.inflateEnd(z)
  catch
    :error, _ -> {:error, {:corrupt, entry.name}}
  end

  defp chunks(_io, _z, _entry, _at, 0, state, _fun), do: {:ok, state}

  defp chunks(io, z, entry, at, left, state, fun) do
    case :file.pread(io, at, min(@chunk, left)) do
      {:ok, chunk} ->
        result =
          if z,
            do: inflated(z, chunk, entry, state, fun),
            else: take(chunk, entry, state, fun)

        with {:ok, state} <- result,
             do: chunks(io, z, entry, at + byte_size(chunk), left - byte_size(chunk), state, fun)

      _ ->
        {:error, {:truncated, entry.name}}
    end
  end

  # `safeInflate` gives a bounded piece at a time, so a bomb is stopped at its first bytes over the size.
  defp inflated(z, input, entry, state, fun) do
    case safe_inflate(z, input) do
      {more, output} ->
        taken = take(IO.iodata_to_binary(output), entry, state, fun)
        continue(more, z, entry, taken, fun)

      :error ->
        {:error, {:corrupt, entry.name}}
    end
  end

  defp continue(_more, _z, _entry, {:error, refusal}, _fun), do: {:error, refusal}
  defp continue(:continue, z, entry, {:ok, state}, fun), do: inflated(z, [], entry, state, fun)
  defp continue(:finished, _z, _entry, {:ok, state}, _fun), do: {:ok, state}

  defp safe_inflate(z, input) do
    :zlib.safeInflate(z, input)
  catch
    :error, _ -> :error
  end

  defp take("", _entry, state, _fun), do: {:ok, state}

  defp take(bytes, entry, state, fun) do
    size = state.size + byte_size(bytes)

    if size > entry.size do
      {:error, {:size_mismatch, entry.name}}
    else
      state = %{
        state
        | size: size,
          crc: :erlang.crc32(state.crc, bytes),
          hash: :crypto.hash_update(state.hash, bytes)
      }

      case fun.(bytes, state.acc) do
        {:cont, acc} -> {:ok, %{state | acc: acc}}
        {:error, refusal} -> {:error, refusal}
      end
    end
  end
end

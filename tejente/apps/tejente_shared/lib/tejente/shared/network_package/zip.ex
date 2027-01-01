defmodule Tejente.Shared.NetworkPackage.Zip do
  @moduledoc """
  The directory of a zip read as hostile input (NP10, NP11, NP13): only the shape `Writer` gives is taken.
  Names are only names of the format, no entry is a link, repeated, encrypted or of another method, both
  headers of an entry say the same, and every byte of the file belongs to one entry or to the directory.
  """
  import Bitwise

  alias Tejente.Shared.NetworkPackage

  @max32 0xFFFFFFFF
  @max16 0xFFFF
  # more than the longest header of an entry of the format
  @directory_bytes_per_entry 256

  @type entry :: %{
          name: String.t(),
          method: :stored | :deflate,
          flags: non_neg_integer(),
          crc: non_neg_integer(),
          compressed: non_neg_integer(),
          size: non_neg_integer(),
          offset: non_neg_integer(),
          data: non_neg_integer() | nil
        }

  @doc "The entries of the zip open in `io`, `%{name => entry}` with where the data of each one starts."
  @spec entries(:file.io_device(), non_neg_integer(), map()) ::
          {:ok, %{String.t() => entry()}} | {:error, NetworkPackage.refusal()}
  def entries(io, file_size, limits) do
    with :ok <- signature(io, file_size),
         {:ok, count, directory_size, directory_at, ending_at} <- ending(io, file_size),
         :ok <- check(count <= limits.max_entries, :too_many_entries, count),
         :ok <-
           check(
             directory_size <= count * @directory_bytes_per_entry,
             :header_mismatch,
             "central directory"
           ),
         :ok <-
           check(directory_at + directory_size == ending_at, :unaccounted_bytes, "directory"),
         {:ok, directory} <- read(io, directory_at, directory_size),
         {:ok, entries} <- central(directory, count, %{}),
         :ok <- sizes(entries, file_size, limits) do
      locals(io, entries, directory_at)
    end
  end

  defp check(true, _reason, _detail), do: :ok
  defp check(false, reason, detail), do: {:error, {reason, detail}}

  defp read(_io, _at, 0), do: {:ok, <<>>}

  defp read(io, at, length) do
    case :file.pread(io, at, length) do
      {:ok, bytes} when byte_size(bytes) == length -> {:ok, bytes}
      _ -> {:error, {:truncated, nil}}
    end
  end

  defp signature(io, size) do
    case size >= 4 and :file.pread(io, 0, 4) do
      {:ok, <<"PK", 3, 4>>} -> :ok
      {:ok, <<"PK", 5, 6>>} -> :ok
      _ -> {:error, {:not_a_package, nil}}
    end
  end

  # The end record is the last 22 bytes: a package has no comment.
  defp ending(_io, size) when size < 22, do: {:error, {:truncated, nil}}

  defp ending(io, size) do
    at = size - 22

    case read(io, at, 22) do
      {:ok,
       <<0x06054B50::little-32, 0::little-16, 0::little-16, count::little-16, count::little-16,
         directory_size::little-32, directory_at::little-32, 0::little-16>>} ->
        if count == @max16 or directory_size == @max32 or directory_at == @max32,
          do: ending64(io, at),
          else: {:ok, count, directory_size, directory_at, at}

      _ ->
        {:error, {:truncated, nil}}
    end
  end

  defp ending64(io, at) when at >= 76 do
    with {:ok, <<record::binary-56, locator::binary-20>>} <- read(io, at - 76, 76),
         <<0x06064B50::little-32, 44::little-64, _versions::little-32, 0::little-32, 0::little-32,
           count::little-64, count::little-64, directory_size::little-64,
           directory_at::little-64>> <- record,
         <<0x07064B50::little-32, 0::little-32, record_at::little-64, 1::little-32>> <- locator,
         true <- record_at == at - 76 do
      {:ok, count, directory_size, directory_at, record_at}
    else
      _ -> {:error, {:header_mismatch, "end of central directory"}}
    end
  end

  defp ending64(_io, _at), do: {:error, {:header_mismatch, "end of central directory"}}

  defp central(<<>>, 0, entries), do: {:ok, entries}

  defp central(
         <<0x02014B50::little-32, _made_by::little-16, _needed::little-16, flags::little-16,
           method::little-16, _time::little-32, crc::little-32, compressed::little-32,
           size::little-32, name_length::little-16, extra_length::little-16,
           comment_length::little-16, disk::little-16, _internal::little-16, external::little-32,
           offset::little-32, name::binary-size(name_length), extra::binary-size(extra_length),
           _comment::binary-size(comment_length), rest::binary>>,
         count,
         entries
       )
       when count > 0 do
    with :ok <- name(name),
         :ok <- check(not is_map_key(entries, name), :duplicate_entry, name),
         :ok <- flags(flags, name),
         {:ok, method} <- method(method, name),
         :ok <- a_file(external, name),
         :ok <- check(comment_length == 0 and disk == 0, :header_mismatch, name),
         {:ok, [size, compressed, offset]} <- zip64([size, compressed, offset], extra, name) do
      entry = %{
        name: name,
        method: method,
        flags: flags,
        crc: crc,
        compressed: compressed,
        size: size,
        offset: offset,
        data: nil
      }

      central(rest, count - 1, Map.put(entries, name, entry))
    end
  end

  defp central(_, _, _), do: {:error, {:header_mismatch, "central directory"}}

  # What is not a name of the format is refused, with its own reason when it tries to leave the package.
  defp name(name) do
    cond do
      String.contains?(name, "\\") ->
        {:error, {:backslash, name}}

      String.starts_with?(name, "/") or name =~ ~r/\A[A-Za-z]:/ ->
        {:error, {:absolute_path, name}}

      Enum.any?(:binary.split(name, "/", [:global]), &(&1 in [".", ".."])) ->
        {:error, {:path_traversal, name}}

      NetworkPackage.kind(name) == :error ->
        {:error, {:unexpected_entry, name}}

      true ->
        :ok
    end
  end

  defp flags(flags, name) do
    cond do
      (flags &&& 0x2041) != 0 -> {:error, {:encrypted, name}}
      (flags &&& 0x0008) != 0 -> {:error, {:data_descriptor, name}}
      true -> :ok
    end
  end

  defp method(0, _name), do: {:ok, :stored}
  defp method(8, _name), do: {:ok, :deflate}
  defp method(_, name), do: {:error, {:unsupported_method, name}}

  # The high half of the external attributes is the unix mode, 0 when the zip says none.
  defp a_file(external, name) do
    case external >>> 16 &&& 0o170000 do
      0o120000 -> {:error, {:link, name}}
      type when type in [0, 0o100000] -> check((external &&& 0x10) == 0, :not_a_file, name)
      _ -> {:error, {:not_a_file, name}}
    end
  end

  # The only extra field taken is Zip64: another one could say another name to another tool.
  defp zip64(values, <<>>, name) do
    if @max32 in values, do: {:error, {:header_mismatch, name}}, else: {:ok, values}
  end

  defp zip64(values, <<1::little-16, length::little-16, field::binary-size(length)>>, name) do
    {values, rest} =
      Enum.map_reduce(values, field, fn
        @max32, <<value::little-64, rest::binary>> -> {value, rest}
        value, rest -> {value, rest}
      end)

    if rest == <<>> and @max32 not in values,
      do: {:ok, values},
      else: {:error, {:header_mismatch, name}}
  end

  defp zip64(_, _, name), do: {:error, {:header_mismatch, name}}

  # Before anything is inflated: what the directory declares has to be within the limits.
  defp sizes(entries, file_size, limits) do
    total = Enum.reduce(entries, 0, fn {_, entry}, total -> total + entry.size end)

    refused =
      Enum.find_value(entries, fn {name, entry} -> refused_size(name, entry, limits) end)

    cond do
      refused ->
        {:error, refused}

      total > limits.max_total_bytes ->
        {:error, {:package_too_large, total}}

      total > limits.max_ratio * file_size + limits.total_ratio_floor_bytes ->
        {:error, {:compression_bomb, nil}}

      true ->
        :ok
    end
  end

  defp refused_size(name, entry, limits) do
    limit =
      if name == NetworkPackage.manifest_path(),
        do: min(limits.max_manifest_bytes, limits.max_entry_bytes),
        else: limits.max_entry_bytes

    cond do
      entry.size > limit ->
        {:entry_too_large, name}

      expands?(entry.size, entry.compressed, limits.ratio_floor_bytes, limits) ->
        {:compression_bomb, name}

      entry.method == :stored and entry.size != entry.compressed ->
        {:size_mismatch, name}

      true ->
        nil
    end
  end

  defp expands?(size, compressed, floor, limits),
    do: size > floor and size > limits.max_ratio * compressed

  # Entries come one after another from the first byte to the directory: nothing hidden, nothing shared.
  defp locals(io, entries, directory_at) do
    entries
    |> Map.values()
    |> Enum.sort_by(& &1.offset)
    |> Enum.reduce_while({0, entries}, fn entry, {expected, entries} ->
      with :ok <- check(entry.offset == expected, :unaccounted_bytes, entry.name),
           {:ok, data} <- local(io, entry) do
        {:cont, {data + entry.compressed, Map.put(entries, entry.name, %{entry | data: data})}}
      else
        error -> {:halt, error}
      end
    end)
    |> case do
      {^directory_at, entries} -> {:ok, entries}
      {:error, refusal} -> {:error, refusal}
      {_, _} -> {:error, {:unaccounted_bytes, "directory"}}
    end
  end

  # The data of the entry starts where its local header ends.
  defp local(io, %{name: name, offset: offset} = entry) do
    with {:ok,
          <<0x04034B50::little-32, _needed::little-16, flags::little-16, method::little-16,
            _time::little-32, crc::little-32, compressed::little-32, size::little-32,
            name_length::little-16, extra_length::little-16>>} <- read(io, offset, 30),
         :ok <-
           check(name_length == byte_size(name) and extra_length <= 64, :header_mismatch, name),
         {:ok, <<local_name::binary-size(^name_length), extra::binary>>} <-
           read(io, offset + 30, name_length + extra_length),
         {:ok, sizes} <- local_sizes(size, compressed, extra, name),
         :ok <-
           check(
             {local_name, flags, method(method, name), crc, sizes} ==
               {name, entry.flags, {:ok, entry.method}, entry.crc, {entry.size, entry.compressed}},
             :header_mismatch,
             name
           ) do
      {:ok, offset + 30 + name_length + extra_length}
    else
      {:error, refusal} -> {:error, refusal}
      _ -> {:error, {:header_mismatch, name}}
    end
  end

  # With Zip64 the local header states both sizes in the field, whichever did not fit.
  defp local_sizes(
         @max32,
         @max32,
         <<1::little-16, 16::little-16, size::little-64, compressed::little-64>>,
         _name
       ),
       do: {:ok, {size, compressed}}

  defp local_sizes(size, compressed, <<>>, _name) when size != @max32 and compressed != @max32,
    do: {:ok, {size, compressed}}

  defp local_sizes(_, _, _, name), do: {:error, {:header_mismatch, name}}
end

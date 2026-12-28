defmodule Tejente.Knowledge.Skills.Application.PackageReader do
  @moduledoc """
  The files of a package, in memory (SK33–SK35, ADR-136). A package is a zip or a text; its bytes are not
  trusted. Nothing is written to disk and nothing is run.

  The sizes and the number of entries a zip declares are never believed: the limits are counted while
  expanding, chunk by chunk. A zip is read only when its directory accounts for all of it, so that no file
  an unzip would write is left out of the comparison.
  """
  import Bitwise

  alias Tejente.Knowledge.Skills.Domain.HouseRules

  @max_bytes 50 * 1024 * 1024
  @max_files 2000
  # directories are not files, but they are walked too
  @max_entries 5 * @max_files
  @max_name 512
  # the largest data descriptor; too short to hide a file, whose header alone is 30 bytes
  @max_gap 24

  @central 0x02014B50
  @local 0x04034B50
  @end_record <<0x50, 0x4B, 5, 6>>

  @type file :: %{path: String.t(), data: binary(), link: boolean(), outside: boolean()}
  @type refusal :: {:too_large, pos_integer()} | :too_many_files | {:repeated_path, String.t()}

  def max_bytes, do: @max_bytes
  def max_files, do: @max_files

  @doc """
  `{:ok, files}`, with the common root folder left out of the paths; `{:unreadable, why}` when the files
  cannot be listed; `{:error, refusal}` when the package is beyond the limits or names a path twice.
  """
  @spec read(binary()) :: {:ok, [file()]} | {:unreadable, String.t()} | {:error, refusal()}
  def read(<<"PK", a, b, _::binary>> = bytes) when {a, b} in [{3, 4}, {5, 6}, {7, 8}] do
    files =
      bytes
      |> directory!()
      |> entries!(bytes)
      |> expand!(bytes)

    {:ok, strip_root(files)}
  catch
    :throw, {:unreadable, why} -> {:unreadable, why}
    :throw, {:refused, refusal} -> {:error, refusal}
  end

  def read(bytes) do
    cond do
      not text?(bytes) ->
        {:unreadable, "this format is not opened: only zip and plain text are"}

      byte_size(bytes) > @max_bytes ->
        {:error, {:too_large, byte_size(bytes)}}

      true ->
        {:ok, [%{path: "SKILL.md", data: bytes, link: false, outside: false}]}
    end
  end

  @doc "Whether the bytes are text: valid UTF-8 with no NUL."
  def text?(bytes), do: String.valid?(bytes) and :binary.match(bytes, <<0>>) == :nomatch

  defp unreadable!(why), do: throw({:unreadable, why})
  defp damaged!, do: unreadable!("the zip is damaged or its directory does not account for it")
  defp refused!(refusal), do: throw({:refused, refusal})

  # ── the directory ────────────────────────────────────────────────────────────────────────────

  # where the central directory starts and ends, as the end record (or its zip64 form) says
  defp directory!(bytes) do
    at = end_record!(bytes)

    <<_::binary-size(^at), _::binary-size(10), count::little-16, size::little-32,
      start::little-32, _::binary>> = bytes

    {start, size, stop} =
      if count == 0xFFFF or size == 0xFFFFFFFF or start == 0xFFFFFFFF,
        do: zip64_directory(bytes, at, {start, size, at}),
        else: {start, size, at}

    if start + size != stop, do: damaged!()
    {start, size}
  end

  # the last record whose comment ends where the file does
  defp end_record!(bytes) do
    size = byte_size(bytes)
    from = max(size - 65_557, 0)

    bytes
    |> :binary.matches(@end_record, scope: {from, size - from})
    |> Enum.reverse()
    |> Enum.find_value(fn {at, _} ->
      case bytes do
        <<_::binary-size(^at), _::binary-size(20), comment::little-16, _::binary>>
        when at + 22 + comment == size ->
          at

        _ ->
          nil
      end
    end) || damaged!()
  end

  defp zip64_directory(bytes, at, plain) when at >= 20 do
    locator = at - 20

    case bytes do
      <<_::binary-size(^locator), 0x07064B50::little-32, _::32, record::little-64, _::binary>>
      when record + 56 <= locator ->
        case bytes do
          <<_::binary-size(^record), 0x06064B50::little-32, _::binary-size(36), size::little-64,
            start::little-64, _::binary>> ->
            {start, size, record}

          _ ->
            damaged!()
        end

      _ ->
        plain
    end
  end

  defp zip64_directory(_bytes, _at, plain), do: plain

  # ── the entries ──────────────────────────────────────────────────────────────────────────────

  # every entry of the directory, with its path and where its data is
  defp entries!({start, size}, bytes) do
    entries = walk(binary_part(bytes, start, size), [], 0, 0)
    once!(entries)

    for %{file?: true} = e <- entries do
      if (e.flags &&& 1) == 1, do: unreadable!("the zip is encrypted")

      if e.method not in [0, 8],
        do: unreadable!("the zip uses a compression that is not read (method #{e.method})")
    end

    located = Enum.map(entries, &locate!(&1, bytes, start))
    covered!(located, start)
    Enum.filter(located, & &1.file?)
  end

  defp walk(<<>>, entries, _files, _all), do: Enum.reverse(entries)

  defp walk(
         <<@central::little-32, _::32, flags::little-16, method::little-16, _::32, crc::little-32,
           csize::little-32, usize::little-32, nlen::little-16, elen::little-16, clen::little-16,
           _::32, attrs::little-32, offset::little-32, name::binary-size(nlen),
           extra::binary-size(elen), _::binary-size(clen), rest::binary>>,
         entries,
         files,
         all
       ) do
    extra = extra_fields(extra, %{})
    shown_name = unicode_name(extra, name)
    # an unzip may go by either name: it is a directory only when both say so
    file? = not (directory?(name) and directory?(shown_name))
    files = if file?, do: files + 1, else: files
    if files > @max_files or all >= @max_entries, do: refused!(:too_many_files)

    {csize, offset} = zip64(extra, usize, csize, offset)

    entry = %{
      raw_name: name,
      name: shown_name,
      file?: file?,
      flags: flags,
      method: method,
      crc: crc,
      csize: csize,
      offset: offset,
      link: (attrs >>> 16 &&& 0o170000) == 0o120000
    }

    walk(rest, [Map.merge(entry, path!(entry)) | entries], files, all + 1)
  end

  defp walk(_other, _entries, _files, _all), do: damaged!()

  defp directory?(name), do: String.ends_with?(name, ["/", "\\"])

  defp extra_fields(
         <<id::little-16, size::little-16, data::binary-size(size), rest::binary>>,
         fields
       ),
       do: extra_fields(rest, Map.put_new(fields, id, data))

  defp extra_fields(_rest, fields), do: fields

  # zip64 keeps, in this order, only the values that did not fit
  defp zip64(extra, usize, csize, offset) do
    data = Map.get(extra, 1, <<>>)
    {_usize, data} = wide(usize, data)
    {csize, data} = wide(csize, data)
    {offset, _data} = wide(offset, data)
    {csize, offset}
  end

  defp wide(0xFFFFFFFF, <<value::little-64, rest::binary>>), do: {value, rest}
  defp wide(0xFFFFFFFF, _data), do: damaged!()
  defp wide(value, data), do: {value, data}

  # the name an unzip writes when the entry carries a Unicode path for it
  defp unicode_name(%{0x7075 => <<1, crc::little-32, unicode::binary>>}, name),
    do: if(:erlang.crc32(name) == crc, do: unicode, else: name)

  defp unicode_name(_extra, name), do: name

  # the path as shown, whether it leaves the folder, and the one two entries may not share
  defp path!(%{name: name}) do
    if byte_size(name) > @max_name,
      do: unreadable!("a path of the zip is longer than #{@max_name} bytes")

    if :binary.match(name, <<0>>) != :nomatch, do: damaged!()

    slashed = :binary.replace(name, "\\", "/", [:global])
    parts = for part <- :binary.split(slashed, "/", [:global]), part not in ["", "."], do: part
    absolute? = String.starts_with?(slashed, "/")
    drive? = match?(<<_, ":", _::binary>>, slashed)
    parts = Enum.map(parts, &shown/1)

    %{
      parts: parts,
      outside: absolute? or drive? or ".." in parts,
      prefix: if(absolute?, do: "/", else: ""),
      key: Enum.join(resolve(parts), "/")
    }
  end

  defp resolve(parts) do
    parts
    |> Enum.reduce([], fn
      "..", [top | above] when top != ".." -> above
      part, above -> [part | above]
    end)
    |> Enum.reverse()
  end

  # a name is shown as written, except what cannot be seen or is not UTF-8
  defp shown(part), do: part |> utf8([]) |> visible()

  defp utf8(<<>>, out), do: out |> Enum.reverse() |> IO.iodata_to_binary()
  defp utf8(<<char::utf8, rest::binary>>, out), do: utf8(rest, [<<char::utf8>> | out])
  defp utf8(<<byte, rest::binary>>, out), do: utf8(rest, ["\\x" <> Base.encode16(<<byte>>) | out])

  defp visible(part) do
    part =
      Regex.replace(~r/[\x00-\x1F\x7F-\x{9F}]/u, part, fn char -> code_point(char) end)

    Regex.replace(HouseRules.invisible(), part, fn char -> code_point(char) end)
  end

  defp code_point(<<char::utf8>>), do: "\\u{" <> Integer.to_string(char, 16) <> "}"

  defp once!(entries) do
    Enum.reduce(entries, MapSet.new(), fn
      %{file?: true, key: ""}, _seen ->
        damaged!()

      %{file?: true, key: key}, seen ->
        if MapSet.member?(seen, key), do: refused!({:repeated_path, key})
        MapSet.put(seen, key)

      _directory, seen ->
        seen
    end)
  end

  # the local header of the entry: it must be there and name the same file
  defp locate!(%{offset: offset, raw_name: name} = e, bytes, directory) do
    case bytes do
      <<_::binary-size(^offset), @local::little-32, _::binary-size(22), nlen::little-16,
        elen::little-16, local::binary-size(nlen), _::binary>>
      when local == name ->
        from = offset + 30 + nlen + elen
        if from + e.csize > directory, do: damaged!()
        Map.put(e, :from, from)

      _ ->
        damaged!()
    end
  end

  # the entries neither share bytes nor leave room for one the directory does not list
  defp covered!(entries, directory) do
    stop =
      entries
      |> Enum.sort_by(& &1.offset)
      |> Enum.reduce(0, fn e, stop ->
        gap = e.offset - stop
        if gap < 0 or gap > @max_gap or (stop == 0 and gap != 0), do: damaged!()
        e.from + e.csize
      end)

    if directory - stop > @max_gap or (entries == [] and directory != 0), do: damaged!()
  end

  # ── expanding ────────────────────────────────────────────────────────────────────────────────

  defp expand!(entries, bytes) do
    {files, _total} =
      Enum.map_reduce(entries, 0, fn e, total ->
        data = content!(e.method, binary_part(bytes, e.from, e.csize), total)
        if :erlang.crc32(data) != e.crc, do: damaged!()

        {%{parts: e.parts, prefix: e.prefix, outside: e.outside, link: e.link, data: data},
         total + byte_size(data)}
      end)

    files
  end

  defp content!(0, stored, total) do
    within!(total + byte_size(stored))
    stored
  end

  defp content!(8, compressed, total) do
    z = :zlib.open()

    try do
      :ok = :zlib.inflateInit(z, -15)
      out = inflate(z, :zlib.safeInflate(z, compressed), total, [])
      # raises when the stream has no end
      :ok = :zlib.inflateEnd(z)
      IO.iodata_to_binary(out)
    catch
      :error, _ -> damaged!()
    after
      :zlib.close(z)
    end
  end

  defp inflate(z, {state, chunk}, total, out) when state in [:continue, :finished] do
    total = total + IO.iodata_length(chunk)
    within!(total)
    out = [out, chunk]

    if state == :finished,
      do: out,
      else: inflate(z, :zlib.safeInflate(z, []), total, out)
  end

  defp inflate(_z, _other, _total, _out), do: damaged!()

  defp within!(total), do: if(total > @max_bytes, do: refused!({:too_large, total}))

  # ── the root folder ──────────────────────────────────────────────────────────────────────────

  defp strip_root(files) do
    inside = Enum.reject(files, & &1.outside)

    root? =
      match?([%{parts: [_, _ | _]} | _], inside) and
        Enum.all?(inside, &match?([_, _ | _], &1.parts)) and
        length(Enum.uniq_by(inside, &hd(&1.parts))) == 1

    Enum.map(files, fn f ->
      parts = if root? and not f.outside, do: tl(f.parts), else: f.parts

      %{
        path: f.prefix <> Enum.join(parts, "/"),
        data: f.data,
        link: f.link,
        outside: f.outside or (f.link and escapes?(parts, f.data))
      }
    end)
  end

  # whether the target of a symlink leads out of the folder of the package
  defp escapes?(parts, target) do
    target = :binary.replace(target, "\\", "/", [:global])

    String.starts_with?(target, "/") or match?(<<_, ":", _::binary>>, target) or
      target
      |> :binary.split("/", [:global])
      |> Enum.reduce_while(length(parts) - 1, fn
        "..", 0 -> {:halt, :out}
        "..", depth -> {:cont, depth - 1}
        part, depth when part in ["", "."] -> {:cont, depth}
        _, depth -> {:cont, depth + 1}
      end) == :out
  end
end

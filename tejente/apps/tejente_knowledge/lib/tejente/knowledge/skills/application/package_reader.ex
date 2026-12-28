defmodule Tejente.Knowledge.Skills.Application.PackageReader do
  @moduledoc """
  The files of a package, in memory (SK33–SK35, ADR-136). A package is a zip or a text; its bytes are not
  trusted. Nothing is written to disk and nothing is run.

  The sizes and the number of entries a zip declares are never believed: the limits are counted while
  expanding, chunk by chunk. A zip is read only when it has one possible reading: every byte belongs to
  one known part (a local header, its data, the exact descriptor of that data, the central directory, the
  zip64 record and its locator, the end record, its comment, the zeros tar pads with) and every part says
  what the others say. So an unzip writes no file that is left out of the comparison, or by another name.
  """
  import Bitwise

  alias Tejente.Knowledge.Skills.Domain.HouseRules

  @max_bytes 50 * 1024 * 1024
  @max_files 2000
  # directories are not files, but they are walked too
  @max_entries 5 * @max_files
  @max_name 512
  # no system follows a longer target, and one is not split into its parts
  @max_target 4096
  # where Finder puts, beside the folder, what a file carries apart from its bytes
  @forks "__MACOSX"
  @descriptor <<0x50, 0x4B, 7, 8>>
  @central 0x02014B50
  @local 0x04034B50
  @central_signature <<0x50, 0x4B, 1, 2>>
  @local_signature <<0x50, 0x4B, 3, 4>>
  @end_record <<0x50, 0x4B, 5, 6>>
  # what a reader looks for from the end of a zip: the end record and the two of zip64
  @closing [@end_record, <<0x50, 0x4B, 6, 6>>, <<0x50, 0x4B, 6, 7>>]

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
    entries = bytes |> directory!() |> entries!(bytes)
    folders = Enum.reject(entries, & &1.file?)

    {:ok, entries |> expand!(bytes) |> rooted!(folders)}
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

  # where the central directory is and how many entries it says it has, by the end record (or zip64)
  defp directory!(bytes) do
    at = end_record!(bytes)

    <<_::binary-size(^at), _::32, disk::little-16, first::little-16, here::little-16,
      all::little-16, size::little-32, start::little-32, _::binary>> = bytes

    if {disk, first} != {0, 0}, do: damaged!()
    {start, size, stop, counts} = zip64_directory(bytes, at, {start, size, [here, all]})
    if start + size != stop, do: damaged!()
    if closing?(binary_part(bytes, start, size)), do: damaged!()
    {start, size, counts}
  end

  # the last signature is the only end record: it ends the file, or only the zeros tar pads with follow
  defp end_record!(bytes) do
    size = byte_size(bytes)
    # the record, the longest comment and the longest padding
    from = max(size - (22 + 65_535 + 10_239), 0)

    case :binary.matches(bytes, @end_record, scope: {from, size - from}) do
      [] -> damaged!()
      matches -> ending!(bytes, matches |> List.last() |> elem(0))
    end
  end

  defp ending!(bytes, at) do
    case bytes do
      <<_::binary-size(^at), _::binary-size(20), length::little-16, comment::binary-size(length),
        rest::binary>> ->
        if closing?(comment) or not padding?(rest), do: damaged!()
        at

      _ ->
        damaged!()
    end
  end

  # a comment or a name that a reader could take for the end of the zip
  defp closing?(bytes), do: :binary.match(bytes, @closing) != :nomatch

  # a tar record is 10,240 bytes, so the padding is shorter
  defp padding?(rest),
    do: byte_size(rest) < 10_240 and rest == :binary.copy(<<0>>, byte_size(rest))

  # the zip64 record is the 56 bytes before its locator, and the directory ends where it starts
  defp zip64_directory(bytes, at, plain) when at >= 20 do
    locator = at - 20

    case bytes do
      <<_::binary-size(^locator), 0x07064B50::little-32, 0::32, record::little-64, 1::little-32,
        _::binary>>
      when record + 56 == locator ->
        zip64_record(bytes, record, plain)

      <<_::binary-size(^locator), 0x07064B50::little-32, _::binary>> ->
        damaged!()

      _ ->
        {elem(plain, 0), elem(plain, 1), at, elem(plain, 2)}
    end
  end

  defp zip64_directory(_bytes, at, {start, size, counts}), do: {start, size, at, counts}

  # what the plain record says must agree with the zip64 one, where it says anything
  defp zip64_record(bytes, record, {plain_start, plain_size, plain_counts}) do
    case bytes do
      <<_::binary-size(^record), 0x06064B50::little-32, 44::little-64, _::32, 0::32, 0::32,
        here::little-64, all::little-64, size::little-64, start::little-64, _::binary>>
      when plain_size in [size, 0xFFFFFFFF] and plain_start in [start, 0xFFFFFFFF] ->
        {start, size, record, [here, all | Enum.reject(plain_counts, &(&1 == 0xFFFF))]}

      _ ->
        damaged!()
    end
  end

  # ── the entries ──────────────────────────────────────────────────────────────────────────────

  # every entry of the directory, with its path and where its data is
  defp entries!({start, size, counts}, bytes) do
    entries = walk(binary_part(bytes, start, size), [], 0, 0)
    if Enum.any?(counts, &(&1 != length(entries))), do: damaged!()
    once!(Enum.map(entries, &Map.put(&1, :path, &1.key)))

    for e <- entries do
      if (e.flags &&& 1) == 1, do: unreadable!("the zip is encrypted")

      if e.method not in [0, 8],
        do: unreadable!("the zip uses a compression that is not read (method #{e.method})")
    end

    limits = limits!(entries, start)
    located = Enum.map(entries, &locate!(&1, bytes, Map.fetch!(limits, &1.offset)))
    covered!(located, bytes, start)
    located
  end

  # where each local record must have ended: where the next one, or the directory, starts
  defp limits!(entries, directory) do
    offsets = entries |> Enum.map(& &1.offset) |> Enum.sort()
    if offsets != Enum.dedup(offsets), do: damaged!()
    offsets |> Enum.zip(Enum.drop(offsets, 1) ++ [directory]) |> Map.new()
  end

  defp walk(<<>>, entries, _files, _all), do: Enum.reverse(entries)

  defp walk(
         <<@central::little-32, _::32, flags::little-16, method::little-16, _::32, crc::little-32,
           csize::little-32, usize::little-32, nlen::little-16, elen::little-16, clen::little-16,
           0::little-16, _::16, attrs::little-32, offset::little-32, name::binary-size(nlen),
           extra::binary-size(elen), _::binary-size(clen), rest::binary>>,
         entries,
         files,
         all
       ) do
    file? = not directory?(name)
    files = if file?, do: files + 1, else: files
    if files > @max_files or all >= @max_entries, do: refused!(:too_many_files)

    {usize, csize, offset} = zip64(extra!(extra, name), usize, csize, offset)

    entry = %{
      name: name,
      file?: file?,
      flags: flags,
      method: method,
      crc: crc,
      csize: csize,
      usize: usize,
      offset: offset,
      link: (attrs >>> 16 &&& 0o170000) == 0o120000
    }

    walk(rest, [Map.merge(entry, path!(entry)) | entries], files, all + 1)
  end

  defp walk(_other, _entries, _files, _all), do: damaged!()

  defp directory?(name), do: String.ends_with?(name, ["/", "\\"])

  # the fields of an extra, which may not name the entry otherwise, nor make another thing of it
  defp extra!(extra, name) do
    fields = extra_fields(extra, [])
    same_name!(fields, name)
    # `tar` takes the mode from this one, and writes a symlink for what the directory calls a file
    if List.keymember?(fields, 0x6C78, 0), do: damaged!()
    fields
  end

  defp extra_fields(
         <<id::little-16, size::little-16, data::binary-size(size), rest::binary>>,
         fields
       ),
       do: extra_fields(rest, [{id, data} | fields])

  # zeros that align may follow; anything else is a field that says it is longer than what there is
  defp extra_fields(rest, fields) do
    if rest != :binary.copy(<<0>>, byte_size(rest)), do: damaged!()
    Enum.reverse(fields)
  end

  defp zip64_field(extra) do
    case for({1, data} <- extra, do: data) do
      [] -> nil
      [data] -> data
      _ -> damaged!()
    end
  end

  # zip64 keeps, in this order, only the values that did not fit; some readers take it for them all
  # the same, so what it holds for a value that did fit must be that value
  defp zip64(extra, usize, csize, offset) do
    values = [usize, csize, offset]
    wanted = Enum.count(values, &(&1 == 0xFFFFFFFF))

    case zip64_field(extra) do
      nil when wanted == 0 ->
        {usize, csize, offset}

      nil ->
        damaged!()

      data when wanted == 0 ->
        same = <<usize::little-64, csize::little-64, offset::little-64>>

        if rem(byte_size(data), 8) != 0 or not String.starts_with?(same, data), do: damaged!()
        {usize, csize, offset}

      data when byte_size(data) == 8 * wanted ->
        {usize, data} = wide(usize, data)
        {csize, data} = wide(csize, data)
        {offset, <<>>} = wide(offset, data)
        {usize, csize, offset}

      _ ->
        damaged!()
    end
  end

  defp wide(0xFFFFFFFF, <<value::little-64, rest::binary>>), do: {value, rest}
  defp wide(value, data), do: {value, data}

  # some unzips write the name of a Unicode path extra instead: it may give no other
  defp same_name!(extra, name) do
    for {0x7075, data} <- extra, not match?(<<_, _::32, ^name::binary>>, data), do: damaged!()
  end

  # the path as shown, whether it leaves the folder, and the one two entries may not share
  defp path!(%{name: name}) do
    if byte_size(name) > @max_name, do: long_name!()

    slashed = :binary.replace(name, "\\", "/", [:global])
    parts = for part <- :binary.split(slashed, "/", [:global]), part not in ["", "."], do: part
    absolute? = String.starts_with?(slashed, "/")
    drive? = match?(<<_, ":", _::binary>>, slashed)
    parts = Enum.map(parts, &shown!/1)
    # what is shown is longer than what is written, and the list is given whole
    if Enum.reduce(parts, 0, &(byte_size(&1) + 1 + &2)) > @max_name + 1, do: long_name!()

    %{
      parts: parts,
      outside: absolute? or drive? or ".." in parts,
      prefix: if(absolute?, do: "/", else: ""),
      key: Enum.join(resolve(parts), "/")
    }
  end

  defp long_name!, do: unreadable!("a path of the zip is longer than #{@max_name} bytes")

  defp resolve(parts) do
    parts
    |> Enum.reduce([], fn
      "..", [top | above] when top != ".." -> above
      part, above -> [part | above]
    end)
    |> Enum.reverse()
  end

  # a name is shown as written, except what cannot be seen or is not UTF-8
  defp shown!(part) do
    part = utf8(part, [])
    # unzip leaves out control characters and a last ";number": the file would have another name
    if Regex.match?(~r/[\x00-\x1F\x7F-\x{9F}]|;[0-9]*\z/u, part),
      do:
        unreadable!("a name of the zip is one that unzip rewrites (control characters, ;number)")

    Regex.replace(HouseRules.invisible(), part, fn char -> code_point(char) end)
  end

  defp utf8(<<>>, out), do: out |> Enum.reverse() |> IO.iodata_to_binary()
  defp utf8(<<char::utf8, rest::binary>>, out), do: utf8(rest, [<<char::utf8>> | out])
  defp utf8(<<byte, rest::binary>>, out), do: utf8(rest, ["\\x" <> Base.encode16(<<byte>>) | out])

  defp code_point(<<char::utf8>>), do: "\\u{" <> Integer.to_string(char, 16) <> "}"

  # No two entries may land on one file: not by the same name on a disk that ignores case or how an
  # accent is spelled, not by a `..` some unzips resolve and others drop, not one being a folder of
  # the other. Keys are sorted with the separator before any other byte, so what would clash is next.
  defp once!(entries) do
    entries
    |> Enum.with_index()
    |> Enum.flat_map(fn {e, at} -> Enum.map(keys!(e), &{&1, not e.file?, at, e.path}) end)
    |> Enum.sort()
    |> apart!()
  end

  defp keys!(%{parts: parts, file?: file?}) do
    resolved = resolve(parts)
    if file? and resolved == [], do: damaged!()
    dropped = Enum.reject(parts, &(&1 == ".."))
    paths = Enum.uniq(for one <- [resolved, dropped], one != [], do: Enum.join(one, "/"))
    for path <- paths, do: path |> fold() |> :binary.replace("/", <<0>>, [:global])
  end

  # how a disk that ignores case and the spelling of accents tells names apart; most are plain ASCII,
  # which is folded much faster
  defp fold(path) do
    if ascii?(path) do
      String.downcase(path, :ascii)
    else
      path
      |> :unicode.characters_to_nfc_binary()
      |> :string.casefold()
      |> :unicode.characters_to_nfc_binary()
    end
  end

  defp ascii?(<<byte, rest::binary>>) when byte < 128, do: ascii?(rest)
  defp ascii?(rest), do: rest == <<>>

  defp apart!([]), do: :ok

  # a folder may be there more than once
  defp apart!([{_key, true, _at, _path} | rest]), do: apart!(rest)

  # an entry has two keys at most, so this looks at no more than a few of those that follow
  defp apart!([{key, false, at, path} | rest]) do
    rest
    |> Enum.take_while(fn {other, _, _, _} -> at_or_under?(other, key) end)
    |> Enum.each(fn {_, _, owner, _} -> if owner != at, do: refused!({:repeated_path, path}) end)

    apart!(rest)
  end

  defp at_or_under?(other, key) do
    size = byte_size(key)

    case other do
      <<^key::binary-size(^size)>> -> true
      <<^key::binary-size(^size), 0, _::binary>> -> true
      _ -> false
    end
  end

  # the local header of the entry: an unzip that goes by it must read what the directory says
  defp locate!(%{offset: offset, name: name, flags: flags, method: method} = e, bytes, limit) do
    case bytes do
      <<_::binary-size(^offset), @local::little-32, _::16, ^flags::little-16, ^method::little-16,
        _::32, crc::little-32, csize::little-32, usize::little-32, nlen::little-16,
        elen::little-16, local::binary-size(nlen), extra::binary-size(elen), _::binary>>
      when local == name ->
        from = offset + 30 + nlen + elen
        # before the extra is read: entries that overlap would have it read once for each
        if from + e.csize > limit, do: damaged!()
        same_local!(e, extra!(extra, name), {crc, usize, csize})
        Map.put(e, :from, from)

      _ ->
        damaged!()
    end
  end

  # with a data descriptor the local header may say nothing of the CRC and sizes, but not another thing
  defp same_local!(e, extra, {crc, usize, csize}) do
    unsaid = if (e.flags &&& 8) == 0, do: [], else: [0]

    {usize, csize} = local_sizes(zip64_field(extra), usize, csize)

    if crc not in [e.crc | unsaid] or usize not in [e.usize | unsaid] or
         csize not in [e.csize | unsaid],
       do: damaged!()
  end

  # the zip64 extra of a local header holds both sizes; a field of the header says them or defers to it
  defp local_sizes(nil, usize, csize), do: {usize, csize}

  defp local_sizes(<<wide_usize::little-64, wide_csize::little-64>>, usize, csize) do
    if usize not in [wide_usize, 0xFFFFFFFF] or csize not in [wide_csize, 0xFFFFFFFF],
      do: damaged!()

    {wide_usize, wide_csize}
  end

  defp local_sizes(_other, _usize, _csize), do: damaged!()

  # from the first byte to the directory: local records, each followed by its descriptor if it has one
  defp covered!([], _bytes, directory), do: if(directory != 0, do: damaged!())

  defp covered!(entries, bytes, directory) do
    sorted = Enum.sort_by(entries, & &1.offset)
    if hd(sorted).offset != 0, do: damaged!()

    sorted
    |> Enum.zip(Enum.map(tl(sorted), & &1.offset) ++ [directory])
    |> Enum.each(fn {e, next} ->
      stop = e.from + e.csize
      if not descriptor?(e, binary_part(bytes, stop, next - stop)), do: damaged!()
    end)
  end

  # exactly the descriptor of the entry: signed or not, with sizes of 32 or 64 bits
  defp descriptor?(%{flags: flags}, after_data) when (flags &&& 8) == 0, do: after_data == <<>>

  defp descriptor?(e, <<@descriptor, rest::binary>>) when byte_size(rest) in [12, 20],
    do: sizes?(e, rest)

  defp descriptor?(e, unsigned), do: sizes?(e, unsigned)

  defp sizes?(e, <<crc::little-32, csize::little-32, usize::little-32>>),
    do: {crc, csize, usize} == {e.crc, e.csize, e.usize}

  defp sizes?(e, <<crc::little-32, csize::little-64, usize::little-64>>),
    do: {crc, csize, usize} == {e.crc, e.csize, e.usize}

  defp sizes?(_e, _other), do: false

  # ── expanding ────────────────────────────────────────────────────────────────────────────────

  # the files of the zip; directories are expanded too, so that none hides bytes
  defp expand!(entries, bytes) do
    {files, _total} =
      Enum.flat_map_reduce(entries, 0, fn e, total ->
        data = content!(e.method, binary_part(bytes, e.from, e.csize), total)
        if byte_size(data) != e.usize or :erlang.crc32(data) != e.crc, do: damaged!()
        if e.method == 0 and (e.flags &&& 8) != 0 and ends_early?(data), do: damaged!()

        {file!(e, data), total + byte_size(data)}
      end)

    files
  end

  defp file!(%{file?: false}, <<>>), do: []
  defp file!(%{file?: false}, _data), do: damaged!()

  defp file!(e, data),
    do: [e |> Map.take([:parts, :prefix, :outside, :link]) |> Map.put(:data, data)]

  # Whether an unzip that reads as the zip arrives would take a part of stored data for its descriptor:
  # one with the signature, whose CRC or size is that of what came before, or one without it, before what
  # looks like the next header. One pass, the CRC carried along: data may be full of signatures.
  defp ends_early?(data) do
    signatures =
      :binary.compile_pattern([@descriptor, @local_signature, @central_signature])

    ends_early?(data, signatures, 0, {0, 0})
  end

  defp ends_early?(data, signatures, from, seen) do
    case :binary.match(data, signatures, scope: {from, byte_size(data) - from}) do
      :nomatch ->
        false

      {at, 4} ->
        # no descriptor seen from here on starts further back than this
        seen = advance(data, seen, max(at - 20, 0))

        cut_at?(data, binary_part(data, at, 4), at, seen) or
          ends_early?(data, signatures, at + 4, seen)
    end
  end

  defp advance(data, {pos, crc}, to) when to > pos,
    do: {to, :erlang.crc32(crc, binary_part(data, pos, to - pos))}

  defp advance(_data, seen, _to), do: seen

  defp cut_at?(data, @descriptor, at, seen) do
    case data do
      <<_::binary-size(^at), _::32, crc::little-32, csize::little-32, _::binary>> ->
        csize == at or crc_to?(data, seen, at, crc)

      <<_::binary-size(^at), _::32, crc::little-32, _::binary>> ->
        crc_to?(data, seen, at, crc)

      _ ->
        false
    end
  end

  defp cut_at?(data, _header, at, seen),
    do: unsigned?(data, at - 12, 32, seen) or unsigned?(data, at - 20, 64, seen)

  defp unsigned?(data, at, bits, seen) when at >= 0 do
    case data do
      <<_::binary-size(^at), crc::little-32, csize::little-size(^bits), usize::little-size(^bits),
        _::binary>>
      when csize == at and usize == at ->
        crc_to?(data, seen, at, crc)

      _ ->
        false
    end
  end

  defp unsigned?(_data, _at, _bits, _seen), do: false

  defp crc_to?(data, seen, at, crc), do: match?({_, ^crc}, advance(data, seen, at))

  defp content!(0, stored, total) do
    within!(total + byte_size(stored))
    stored
  end

  defp content!(8, compressed, total) do
    z = :zlib.open()

    try do
      # bytes after the end of the stream are an error, not ignored
      :ok = :zlib.inflateInit(z, -15, :error)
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

  # The files without their common root folder, checked once more: two names may become one. The forks
  # Finder keeps beside the folder follow it: they neither make nor unmake a common root.
  defp rooted!(files, folders) do
    root = root(files)
    files = Enum.map(files, &file_in(&1, root))

    once!(
      Enum.map(files, &Map.put(&1, :file?, true)) ++
        Enum.map(folders, &Map.merge(&1, %{parts: parts_in(&1, root), path: &1.key}))
    )

    Enum.map(files, &Map.take(&1, [:path, :data, :link, :outside]))
  end

  defp root(files) do
    inside = Enum.reject(files, &(&1.outside or match?([@forks | _], &1.parts)))

    with [%{parts: [root, _ | _]} | _] <- inside,
         true <- Enum.all?(inside, &match?([^root, _ | _], &1.parts)) do
      root
    else
      _ -> nil
    end
  end

  defp parts_in(%{outside: false, parts: parts}, root) when is_binary(root),
    do: strip(parts, root)

  defp parts_in(%{parts: parts}, _root), do: parts

  defp file_in(f, root) do
    parts = parts_in(f, root)

    %{
      parts: parts,
      path: f.prefix <> Enum.join(parts, "/"),
      data: f.data,
      link: f.link,
      outside: f.outside or (f.link and escapes?(parts, f.data))
    }
  end

  defp strip([@forks, root | [_ | _] = rest], root), do: [@forks | rest]

  defp strip([@forks, name] = parts, root),
    do: if(name == "._" <> root, do: [@forks, "._"], else: parts)

  defp strip([root | rest], root), do: rest
  defp strip(parts, _root), do: parts

  # whether the target of a symlink leads out of the folder of the package
  defp escapes?(_parts, target) when byte_size(target) > @max_target, do: true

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

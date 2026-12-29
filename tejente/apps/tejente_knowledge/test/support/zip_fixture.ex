defmodule Tejente.Knowledge.Test.ZipFixture do
  @moduledoc """
  Zips built byte by byte, so that a test can lie in any header (SK34). An entry is `{name, data}` or
  `{name, data, opts}`; `opts`: `method` (8 by default, 0 stored), `flags`, `crc`, `csize`, `usize`,
  `local_name`, `attrs` (external attributes), `extra` (central), `raw` (the compressed bytes as they are),
  `descriptor` (sizes and crc only after the data), `zip64` (sizes and offset in the extra field), `at` (only a
  directory entry, pointing at that offset), and what the local header says when it is not what the
  directory says: `local_flags`, `local_method`, `local_crc`, `local_csize`, `local_usize`,
  `local_extra`; `trailer` (what follows the data, the descriptor by default), `after` (bytes past it) and
  `comment` (of the directory entry).
  """

  @doc """
  The zip of `entries`. `opts`: `count` (the number the end record claims), `gap` (bytes before the
  directory), `zip64`; `plain: true` keeps the real values in the end record beside the zip64 one, and
  `plain_start` lies there.
  """
  def zip(entries, opts \\ []) do
    {locals, centrals, size} =
      Enum.reduce(entries, {[], [], 0}, fn entry, {locals, centrals, offset} ->
        {name, data, o} = normalize(entry)
        {local, central} = entry({name, data, o}, Map.get(o, :at, offset))
        local = if Map.has_key?(o, :at), do: "", else: local
        {[locals, local], [centrals, central], offset + byte_size(local)}
      end)

    gap = Keyword.get(opts, :gap, "")
    directory = IO.iodata_to_binary(centrals)
    start = size + byte_size(gap)
    count = Keyword.get(opts, :count, length(entries))

    IO.iodata_to_binary([
      locals,
      gap,
      directory,
      finish(count, byte_size(directory), start, opts)
    ])
  end

  @doc "The raw deflate stream of `data`."
  def deflate(data) do
    z = :zlib.open()
    :ok = :zlib.deflateInit(z, :default, :deflated, -15, 8, :default)
    out = :zlib.deflate(z, data, :finish)
    :zlib.close(z)
    IO.iodata_to_binary(out)
  end

  defp normalize({name, data}), do: {name, data, %{}}
  defp normalize({name, data, opts}), do: {name, data, Map.new(opts)}

  defp entry({name, data, o}, offset) do
    method = Map.get(o, :method, 8)
    body = Map.get_lazy(o, :raw, fn -> if method == 8, do: deflate(data), else: data end)
    descriptor? = Map.get(o, :descriptor, false)
    flags = Map.get(o, :flags, 0) |> Bitwise.bor(if(descriptor?, do: 8, else: 0))
    crc = Map.get_lazy(o, :crc, fn -> :erlang.crc32(data) end)
    csize = Map.get(o, :csize, byte_size(body))
    usize = Map.get(o, :usize, byte_size(data))
    local_name = Map.get(o, :local_name, name)
    {lcrc, lcsize, lusize} = if descriptor?, do: {0, 0, 0}, else: {crc, csize, usize}

    trailer =
      Map.get_lazy(o, :trailer, fn ->
        if descriptor?,
          do: <<0x08074B50::little-32, crc::little-32, csize::little-32, usize::little-32>>,
          else: ""
      end)

    after_it = Map.get(o, :after, "")
    comment = Map.get(o, :comment, "")
    local_extra = Map.get(o, :local_extra, "")

    local =
      <<0x04034B50::little-32, 20::little-16, Map.get(o, :local_flags, flags)::little-16,
        Map.get(o, :local_method, method)::little-16, 0::little-32,
        Map.get(o, :local_crc, lcrc)::little-32, Map.get(o, :local_csize, lcsize)::little-32,
        Map.get(o, :local_usize, lusize)::little-32, byte_size(local_name)::little-16,
        byte_size(local_extra)::little-16, local_name::binary, local_extra::binary, body::binary,
        trailer::binary, after_it::binary>>

    {cusize, ccsize, coffset, extra} =
      if Map.get(o, :zip64, false) do
        {0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
         <<1::little-16, 24::little-16, usize::little-64, csize::little-64, offset::little-64>>}
      else
        {usize, csize, offset, Map.get(o, :extra, "")}
      end

    central =
      <<0x02014B50::little-32, 0x0314::little-16, 20::little-16, flags::little-16,
        method::little-16, 0::little-32, crc::little-32, ccsize::little-32, cusize::little-32,
        byte_size(name)::little-16, byte_size(extra)::little-16, byte_size(comment)::little-16,
        0::little-16, 0::little-16, Map.get(o, :attrs, 0)::little-32, coffset::little-32,
        name::binary, extra::binary, comment::binary>>

    {local, central}
  end

  defp finish(count, dir_size, start, opts) do
    if Keyword.get(opts, :zip64, false) do
      plain =
        if Keyword.get(opts, :plain, false),
          do: end_record(count, dir_size, Keyword.get(opts, :plain_start, start)),
          else: end_record(0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF)

      <<0x06064B50::little-32, 44::little-64, 45::little-16, 45::little-16, 0::little-32,
        0::little-32, count::little-64, count::little-64, dir_size::little-64, start::little-64,
        0x07064B50::little-32, 0::little-32, start + dir_size::little-64, 1::little-32,
        plain::binary>>
    else
      end_record(min(count, 0xFFFF), dir_size, start)
    end
  end

  defp end_record(count, dir_size, start),
    do:
      <<0x06054B50::little-32, 0::little-32, count::little-16, count::little-16,
        dir_size::little-32, start::little-32, 0::little-16>>
end

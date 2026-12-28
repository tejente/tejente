defmodule Tejente.Knowledge.Test.ZipFixture do
  @moduledoc """
  Zips built byte by byte, so that a test can lie in any header (SK34). An entry is `{name, data}` or
  `{name, data, opts}`; `opts`: `method` (8 by default, 0 stored), `flags`, `crc`, `csize`, `usize`,
  `local_name`, `attrs` (external attributes), `extra` (central), `raw` (the compressed bytes as they are),
  `descriptor` (sizes and crc only after the data), `zip64` (sizes and offset in the extra field), `at` (only a
  directory entry, pointing at that offset).
  """

  @doc "The zip of `entries`. `opts`: `count` (the number the end record claims), `gap` (bytes before the directory), `zip64`."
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
      if descriptor?,
        do: <<0x08074B50::little-32, crc::little-32, csize::little-32, usize::little-32>>,
        else: ""

    local =
      <<0x04034B50::little-32, 20::little-16, flags::little-16, method::little-16, 0::little-32,
        lcrc::little-32, lcsize::little-32, lusize::little-32, byte_size(local_name)::little-16,
        0::little-16, local_name::binary, body::binary, trailer::binary>>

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
        byte_size(name)::little-16, byte_size(extra)::little-16, 0::little-16, 0::little-16,
        0::little-16, Map.get(o, :attrs, 0)::little-32, coffset::little-32, name::binary,
        extra::binary>>

    {local, central}
  end

  defp finish(count, dir_size, start, opts) do
    if Keyword.get(opts, :zip64, false) do
      <<0x06064B50::little-32, 44::little-64, 45::little-16, 45::little-16, 0::little-32,
        0::little-32, count::little-64, count::little-64, dir_size::little-64, start::little-64,
        0x07064B50::little-32, 0::little-32, start + dir_size::little-64, 1::little-32,
        0x06054B50::little-32, 0::little-32, 0xFFFF::little-16, 0xFFFF::little-16,
        0xFFFFFFFF::little-32, 0xFFFFFFFF::little-32, 0::little-16>>
    else
      count = min(count, 0xFFFF)

      <<0x06054B50::little-32, 0::little-32, count::little-16, count::little-16,
        dir_size::little-32, start::little-32, 0::little-16>>
    end
  end
end

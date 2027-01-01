defmodule Tejente.Shared.NetworkPackage.Json do
  @moduledoc """
  The JSON of a package, which is hostile input (NP13). Decoding takes many times the memory of the text, so the
  text is first read once, keeping only three counts, and refused when it nests deeper than `max_depth`, says
  more values than allowed (each `{`, `[`, `:` and `,` outside a string announces one) or has a number longer
  than `max_number_chars`. It does not check that the text is JSON: the decoder does.
  """

  @doc "`:ok`, or `{:error, :too_complex}` when `text` is beyond the limits."
  @spec check(binary(), pos_integer(), map()) :: :ok | {:error, :too_complex}
  def check(text, max_values, %{max_depth: depth, max_number_chars: digits}),
    do: scan(text, 0, 0, 0, {depth, max_values, digits})

  @doc "`text` decoded, once it is within the limits. No failure of the decoder gets out."
  @spec decode(binary(), pos_integer(), map()) ::
          {:ok, term()} | {:error, :too_complex | :invalid}
  def decode(text, max_values, limits) do
    with :ok <- check(text, max_values, limits), do: decoded(text)
  end

  # The decoder answers what is not JSON and raises on what it cannot hold, such as a huge integer.
  defp decoded(text) do
    case JSON.decode(text) do
      {:ok, term} -> {:ok, term}
      {:error, _} -> {:error, :invalid}
    end
  catch
    _, _ -> {:error, :invalid}
  end

  # `depth` open, `values` announced so far and the length of the `number` being read.
  defp scan(<<?", rest::binary>>, depth, values, _number, max),
    do: string(rest, depth, values, max)

  defp scan(<<char, rest::binary>>, depth, values, _number, {max_depth, max_values, _} = max)
       when char in [?{, ?[] do
    if depth < max_depth and values < max_values,
      do: scan(rest, depth + 1, values + 1, 0, max),
      else: {:error, :too_complex}
  end

  defp scan(<<char, rest::binary>>, depth, values, _number, {_, max_values, _} = max)
       when char in [?,, ?:] do
    if values < max_values,
      do: scan(rest, depth, values + 1, 0, max),
      else: {:error, :too_complex}
  end

  defp scan(<<char, rest::binary>>, depth, values, _number, max) when char in [?}, ?]],
    do: scan(rest, depth - 1, values, 0, max)

  defp scan(<<char, rest::binary>>, depth, values, number, {_, _, max_number} = max)
       when char in ?0..?9 or char in [?-, ?+, ?., ?e, ?E] do
    if number < max_number,
      do: scan(rest, depth, values, number + 1, max),
      else: {:error, :too_complex}
  end

  defp scan(<<_, rest::binary>>, depth, values, _number, max),
    do: scan(rest, depth, values, 0, max)

  defp scan(<<>>, _depth, _values, _number, _max), do: :ok

  defp string(<<?\\, _, rest::binary>>, depth, values, max), do: string(rest, depth, values, max)
  defp string(<<?", rest::binary>>, depth, values, max), do: scan(rest, depth, values, 0, max)
  defp string(<<_, rest::binary>>, depth, values, max), do: string(rest, depth, values, max)
  defp string(<<>>, _depth, _values, _max), do: :ok
end

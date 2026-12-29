defmodule Tejente.Knowledge.ExternalSystems.Domain.Addresses do
  @moduledoc """
  Takes the e-mail addresses out of a text (XN7, ADR-142). Pure, and its time grows with the length of the
  text: the text is cut once into tokens and every at sign, in any of the ways it is written, is looked at
  whatever stands around it. What follows it is read forwards; when that is the domain of an address, what
  precedes it is taken backwards up to a separator or what was already taken. Invisible characters are read
  over, so a text that holds an address comes back without them.
  """

  @removed "[e-mail removed]"

  # zero width, soft hyphen, word joiner, BOM and the rest of what is not seen
  @invisible "[\\p{Cf}\\x{034F}\\x{180B}-\\x{180D}\\x{FE00}-\\x{FE0F}]"

  # written as it is, wide, encoded once or more, or as an entity
  @at "@|＠|﹫|%(?:25)*+(?:40|EF%(?:25)*+(?:BC%(?:25)*+A0|B9%(?:25)*+AB))" <>
        "|&#0*+(?:64|65312|65131);|&#x0*+(?:40|FF20|FE6B);|&commat;|\\\\u0040"
  @dot "\\.|．|。|｡|%(?:25)*+2E"
  @label "[\\p{L}\\p{M}\\p{N}_\\-]++"
  # what ends a local part, besides quotes, brackets and backslashes
  @apart "\\s\\x00-\\x1f<>():;,、，：；（）“”«»「」【】《》"

  # Markdown may write a backslash before a sign: it goes with the sign
  @escape "\\\\?"
  @escaped "\\\\[!#$%&'*+/=?^`{|}~]"

  # one group for each kind: the number of captures says which it was
  @token "(#{@escape}(?:#{@at}))|(#{@escape}(?:#{@dot}))|((?:\\\\(?=[_\\-])|#{@label})++)" <>
           "|([#{@apart}]++)|(#{@escaped}|.)"

  # as long as a local part or a domain literal may be, in bytes
  @quoted 256
  @literal 100

  @spec remove(String.t()) :: String.t()
  def remove(text) do
    seen = Regex.replace(regex(@invisible), text, "")

    with true <- Regex.match?(regex(@at), seen),
         tokens = tokens(seen),
         [_ | _] = ranges <- ranges(tokens) do
      rebuild(tokens, ranges)
    else
      _ -> text
    end
  end

  defp regex(source), do: Regex.compile!(source, "ius")

  defp tokens(text) do
    @token
    |> regex()
    |> Regex.scan(text)
    |> Enum.map(fn [token | groups] -> {kind(length(groups), token), token} end)
    |> List.to_tuple()
  end

  defp kind(1, _), do: :at
  defp kind(2, "。"), do: :stop
  defp kind(2, _), do: :dot
  defp kind(3, _), do: :label
  defp kind(4, _), do: :apart
  defp kind(5, "\""), do: :quote
  defp kind(5, "\\"), do: :apart
  defp kind(5, "["), do: :open
  defp kind(5, "]"), do: :close
  defp kind(5, _), do: :other

  defp at(tokens, i) when i >= 0 and i < tuple_size(tokens), do: elem(tokens, i)
  defp at(_tokens, _i), do: {:end, ""}

  # the runs of tokens to take out, `{first, last}`, in order and apart from each other
  defp ranges(tokens) do
    0..(tuple_size(tokens) - 1)
    |> Enum.reduce([], fn i, ranges ->
      taken = taken(ranges)

      with {:at, _} <- elem(tokens, i),
           true <- i > taken,
           last when is_integer(last) <- domain(tokens, i),
           first = local(tokens, i, taken),
           # an at sign with nothing before it is a mention, unless what stood there was just taken
           true <- first < i or taken == i - 1 do
        add(ranges, first, last)
      else
        _ -> ranges
      end
    end)
    |> Enum.reverse()
  end

  defp taken([]), do: -1
  defp taken([{_, last} | _]), do: last

  defp add([{first, last} | ranges], from, to) when from <= last + 1, do: [{first, to} | ranges]
  defp add(ranges, from, to), do: [{from, to} | ranges]

  # the last token of the domain of an address that follows the at sign at `i`, or `nil`
  defp domain(tokens, i) do
    case at(tokens, i + 1) do
      {:open, _} -> literal(tokens, i + 2, 0)
      {:label, label} -> named(tokens, i + 1, [label])
      _ -> nil
    end
  end

  defp literal(tokens, i, length) do
    {kind, token} = at(tokens, i)

    cond do
      kind == :close and length > 0 -> i
      kind in [:end, :close, :open] or length > @literal -> nil
      String.match?(token, ~r/\s/u) -> nil
      true -> literal(tokens, i + 1, length + byte_size(token))
    end
  end

  # `i` is the last label read
  defp named(tokens, i, labels) do
    with {dot, _} when dot in [:dot, :stop] <- at(tokens, i + 1),
         {:label, label} <- at(tokens, i + 2) do
      named(tokens, i + 2, [label | labels])
    else
      _ -> if address?(Enum.reverse(labels)), do: i
    end
  end

  # a top level name after the first label, an IP or `localhost`; `react@18.2.0` and `pkg@latest` are none
  defp address?([name]), do: String.downcase(name) == "localhost"

  defp address?([_ | rest] = labels),
    do: Enum.any?(rest, &String.match?(&1, ~r/^\p{L}/u)) or ip?(labels)

  # what is stuck after the last number does not hide it
  defp ip?([a, b, c, d]),
    do: Enum.all?([a, b, c], &String.match?(&1, ~r/^\d+$/)) and String.match?(d, ~r/^\d/)

  defp ip?(_labels), do: false

  # the first token of the local part that ends before the at sign at `i`; `i` itself when there is none
  defp local(tokens, i, taken) do
    case at(tokens, i - 1) do
      {:quote, _} ->
        case opening(tokens, i - 2, taken, 0) do
          nil -> i
          first -> back(tokens, first - 1, taken)
        end

      _ ->
        back(tokens, i - 1, taken)
    end
  end

  defp back(tokens, i, taken) do
    if i > taken and elem(at(tokens, i), 0) not in [:apart, :stop, :quote, :open, :close],
      do: back(tokens, i - 1, taken),
      else: i + 1
  end

  defp opening(tokens, i, taken, length) do
    {kind, token} = at(tokens, i)

    cond do
      i <= taken or length > @quoted -> nil
      # one written `\"` is part of what is quoted
      kind == :quote and elem(at(tokens, i - 1), 1) != "\\" -> i
      true -> opening(tokens, i - 1, taken, length + byte_size(token))
    end
  end

  defp rebuild(tokens, ranges) do
    {parts, rest} =
      Enum.flat_map_reduce(ranges, 0, fn {first, last}, from ->
        {[slice(tokens, from, first - 1), @removed], last + 1}
      end)

    IO.iodata_to_binary([parts, slice(tokens, rest, tuple_size(tokens) - 1)])
  end

  defp slice(tokens, from, to), do: for(i <- from..to//1, do: elem(elem(tokens, i), 1))
end

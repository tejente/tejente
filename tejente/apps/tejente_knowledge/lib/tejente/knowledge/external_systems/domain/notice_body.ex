defmodule Tejente.Knowledge.ExternalSystems.Domain.NoticeBody do
  @moduledoc """
  The last pass over a composed notice (XN7, XN8, ADR-142). Pure: every text loses the e-mail addresses
  written in it, and a notice above 1 MB is cut until it fits, the oldest history and the longest texts
  first, and says so in `truncated`. It only sees what was composed, so neither tells of what was left out.
  """

  @max_bytes 1_000_000
  @removed "[e-mail removed]"

  # applied one after another until the notice fits
  @cuts [
    {:history, 50},
    {:text, 4000},
    {:text, 2000},
    {:text, 1000},
    {:history, 10},
    {:text, 500},
    {:notes, 20},
    {:text, 200},
    {:notes, 5},
    {:history, 0},
    {:notes, 0},
    {:lists, 100},
    {:lists, 50},
    {:lists, 20},
    {:lists, 5},
    {:lists, 0}
  ]

  # An address is what stands before an at sign, the at sign and a domain. The at sign may be written
  # encoded (also more than once), as an entity or as its wide forms. Every repetition is possessive and a
  # match starts only where a local part may start, so the time grows with the length of the text.
  @at "(?:@|＠|﹫|%(?:25)*+(?:40|EF%(?:25)*+(?:BC%(?:25)*+A0|B9%(?:25)*+AB))" <>
        "|&#0*+(?:64|65312|65131);|&#x0*+(?:40|FF20|FE6B);|&commat;|\\\\u0040)"
  # what cannot be part of a local part; `%`, `&` and `\\` may, when they do not begin an at sign
  @apart "\\s\\x00-\\x1f<>()\\[\\]:;,\"\u3001\u3002\uff0c\uff1a\uff1b\uff08\uff09\u201c\u201d\u00ab\u00bb\u300c\u300d\u3010\u3011\u300a\u300b"
  @local "(?:(?<![^#{@apart}@＠﹫])(?:[^#{@apart}@＠﹫%&\\\\]++|(?!#{@at})[%&\\\\])++" <>
           "|\"(?:[^\"\\\\\\r\\n]|\\\\.){0,256}+\")"
  @dot "(?:\\.|\uff0e|\u3002|\uff61|%(?:25)*+2E)"
  @label "[\\p{L}\\p{M}\\p{N}_\\-]++"
  # every at sign that follows is taken in the same match, so `a@b@acme.com` cannot keep a part
  @address @local <>
             "(?:" <>
             @at <> "(?:\\[[^\\]\\s]{1,100}+\\]|#{@label}(?:#{@dot}#{@label})*+))++"

  @doc """
  The bytes of the notice: `notice` has atom keys and `case` with `history`, `phases` and `works`. `cut?`
  says that something was already left out when it was composed.
  """
  @spec encode(map(), boolean()) :: binary()
  def encode(notice, cut? \\ false) do
    how = Enum.map([@address, @at, @dot], &Regex.compile!(&1, "iu"))
    notice = clean(notice, how)
    fit(notice, JSON.encode!(Map.put(notice, :truncated, cut?)), @cuts)
  end

  defp clean(%{} = map, how), do: Map.new(map, fn {k, v} -> {k, clean(v, how)} end)
  defp clean(list, how) when is_list(list), do: Enum.map(list, &clean(&1, how))

  defp clean(text, [address, at, dot]) when is_binary(text),
    do: Regex.replace(address, text, &without(&1, at, dot))

  defp clean(other, _how), do: other

  # removed when what follows any of its at signs is a domain literal, a domain with a top level name, an IP
  # or `localhost`; `react@18.2.0` and a name of one word such as `pkg@latest` stay
  defp without(found, at, dot) do
    [_local | domains] = Regex.split(at, found)

    if Enum.any?(domains, &address_domain?(&1, dot)), do: @removed, else: found
  end

  defp address_domain?("[" <> _, _dot), do: true

  defp address_domain?(domain, dot) do
    case Regex.split(dot, domain) do
      [name] -> String.downcase(name) == "localhost"
      labels -> String.match?(List.last(labels), ~r/^\p{L}/u) or ip?(labels)
    end
  end

  defp ip?(labels), do: length(labels) == 4 and Enum.all?(labels, &String.match?(&1, ~r/^\d+$/))

  defp fit(_notice, body, _cuts) when byte_size(body) <= @max_bytes, do: body
  defp fit(_notice, body, []), do: body

  defp fit(notice, _body, [cut | cuts]) do
    notice = cut(notice, cut)
    fit(notice, JSON.encode!(Map.put(notice, :truncated, true)), cuts)
  end

  defp cut(notice, {:history, keep}),
    do: update_in(notice, [:case, :history], &Enum.take(&1, -keep))

  defp cut(notice, {:text, length}), do: shorten(notice, length)

  # the notes of each work, the latest kept
  defp cut(notice, {:notes, keep}) do
    notes = fn
      %{work: %{notes: notes} = work} = step ->
        %{step | work: %{work | notes: Enum.take(notes, -keep)}}

      %{notes: notes} = work ->
        %{work | notes: Enum.take(notes, -keep)}

      other ->
        other
    end

    notice
    |> update_in([:case, :phases], &Enum.map(&1, notes))
    |> update_in([:case, :works], &Enum.map(&1, notes))
  end

  # the last resort of a case that holds thousands of things
  defp cut(notice, {:lists, keep}) do
    Enum.reduce([:phases, :works, :entities, :claims, :pointers, :gaps, :documents], notice, fn
      :phases, acc -> update_in(acc, [:case, :phases], &Enum.take(&1, -keep))
      key, acc -> update_in(acc, [:case, key], &Enum.take(&1, keep))
    end)
  end

  defp shorten(%{} = map, length), do: Map.new(map, fn {k, v} -> {k, shorten(v, length)} end)
  defp shorten(list, length) when is_list(list), do: Enum.map(list, &shorten(&1, length))

  defp shorten(text, length) when is_binary(text) do
    if byte_size(text) > length and String.length(text) > length,
      do: String.slice(text, 0, length) <> "…",
      else: text
  end

  defp shorten(other, _length), do: other
end

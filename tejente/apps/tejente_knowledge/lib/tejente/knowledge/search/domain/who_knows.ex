defmodule Tejente.Knowledge.Search.Domain.WhoKnows do
  @moduledoc """
  Whom to ask about something (WN1–WN4, WN8). Pure: it takes what the caller may read, already filtered,
  and says who comes out, with which reasons and in which order.

  It tells who wrote, not who knows most: there is no score. The responsibles of the entities the question
  names go first, in the order of the entities; then who wrote, the latest first, then by actor id. Somebody
  with both reasons comes once, with both.
  """

  @shown_ids 3
  @min_words 3

  @type responsible :: %{actor: String.t(), entity: %{id: String.t(), name: String.t()}}
  @type writing :: %{actor: String.t(), claim: String.t(), at: DateTime.t() | nil}

  @doc """
  `[%{actor, reasons}]`. A reason is `%{reason: :responsible, entity_id, entity}` or
  `%{reason: :wrote, claims, ids, last}`: how many claims, at most #{@shown_ids} of their ids, the latest
  first, and when the last one was written (absent when nothing says it).
  """
  @spec people([responsible()], [writing()]) :: [%{actor: String.t(), reasons: [map()]}]
  def people(responsibles, writings) do
    wrote = writings |> Enum.group_by(& &1.actor) |> Map.new(&wrote/1)
    named = Enum.group_by(responsibles, & &1.actor)
    first = responsibles |> Enum.map(& &1.actor) |> Enum.uniq()

    rest =
      wrote
      |> Enum.reject(fn {actor, _} -> Map.has_key?(named, actor) end)
      |> Enum.sort_by(fn {actor, reason} -> {-stamp(reason[:last]), actor} end)
      |> Enum.map(&elem(&1, 0))

    for actor <- first ++ rest do
      %{actor: actor, reasons: responsible_reasons(named[actor]) ++ List.wrap(wrote[actor])}
    end
  end

  @doc "Whether `question` is one concrete question, fit for a gap (WN8): a bare topic is not."
  @spec concrete?(String.t()) :: boolean()
  def concrete?(question) do
    question = String.trim(question)
    marks = ~r/[?？]/u |> Regex.scan(question) |> length()

    marks == 1 and String.match?(question, ~r/[?？]$/u) and
      length(Regex.scan(~r/[\p{L}\p{N}]+/u, question)) >= @min_words
  end

  defp responsible_reasons(nil), do: []

  defp responsible_reasons(list),
    do: Enum.map(list, &%{reason: :responsible, entity_id: &1.entity.id, entity: &1.entity.name})

  # one writing per claim, the latest of the person on it
  defp wrote({actor, writings}) do
    claims =
      writings
      |> Enum.group_by(& &1.claim)
      |> Enum.map(fn {claim, list} -> {claim, list |> Enum.map(& &1.at) |> latest()} end)
      |> Enum.sort_by(fn {claim, at} -> {-stamp(at), claim} end)

    reason = %{
      reason: :wrote,
      claims: length(claims),
      ids: claims |> Enum.take(@shown_ids) |> Enum.map(&elem(&1, 0))
    }

    case claims |> hd() |> elem(1) do
      nil -> {actor, reason}
      at -> {actor, Map.put(reason, :last, at)}
    end
  end

  defp latest(dates), do: dates |> Enum.reject(&is_nil/1) |> Enum.max(DateTime, fn -> nil end)

  defp stamp(nil), do: 0
  defp stamp(at), do: DateTime.to_unix(at, :microsecond)
end

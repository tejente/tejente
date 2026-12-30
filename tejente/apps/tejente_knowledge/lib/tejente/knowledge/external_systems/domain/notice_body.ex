defmodule Tejente.Knowledge.ExternalSystems.Domain.NoticeBody do
  @moduledoc """
  The last pass over a composed notice (XN7, XN8, ADR-142). Pure: every text loses the e-mail addresses
  written in it, but the values of a submission (`Submitted`, FM51), and a notice above 1 MB is cut until it fits, the oldest history and the longest texts
  first, and says so in `truncated`. It only sees what was composed, so neither tells of what was left out.
  """

  alias Tejente.Knowledge.ExternalSystems.Domain.Addresses

  defmodule Submitted do
    @moduledoc """
    A value somebody sent through a form (FM51): it goes as it was sent, e-mail addresses included. A struct,
    so that no text nor key that a member wrote can pass for it: only who composes a submission makes one.
    """
    @enforce_keys [:value]
    defstruct [:value]
  end

  @max_bytes 1_000_000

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

  @doc """
  The bytes of the notice: `notice` has atom keys and `case` with `history`, `phases` and `works`. `cut?`
  says that something was already left out when it was composed. `whole` is added as it is: the links of a
  phase and their code, which nobody wrote and nothing may cut.
  """
  @spec encode(map(), boolean(), map()) :: binary()
  def encode(notice, cut? \\ false, whole \\ %{}) do
    notice = clean(notice)
    fit(notice, whole, encoded(notice, whole, cut?), @cuts)
  end

  defp encoded(notice, whole, cut?),
    do: notice |> Map.merge(whole) |> Map.put(:truncated, cut?) |> JSON.encode!()

  defp clean(%Submitted{value: value}), do: value
  defp clean(%{} = map), do: Map.new(map, fn {k, v} -> {k, clean(v)} end)
  defp clean(list) when is_list(list), do: Enum.map(list, &clean/1)
  defp clean(text) when is_binary(text), do: Addresses.remove(text)
  defp clean(other), do: other

  defp fit(_notice, _whole, body, _cuts) when byte_size(body) <= @max_bytes, do: body
  defp fit(_notice, _whole, body, []), do: body

  defp fit(notice, whole, _body, [cut | cuts]) do
    notice = cut(notice, cut)
    fit(notice, whole, encoded(notice, whole, true), cuts)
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

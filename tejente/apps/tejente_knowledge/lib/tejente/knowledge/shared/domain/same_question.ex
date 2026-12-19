defmodule Tejente.Knowledge.Shared.Domain.SameQuestion do
  @moduledoc """
  Two questions are the same only if they have the same content words and the
  same facts (ADR-029): accents, plurals, word order and
  framing words are ignored. A synonym opens a second gap; joining two different
  questions would lose one of them.
  """
  alias Tejente.Knowledge.Shared.Domain.Facts

  @framing ~w(
    a al con de del e el en entre es esta estan este esto ha han hay la las le les lo los me mi nos nuestra nuestras
    nuestro nuestros o para por que se segun ser si son su sus un una unas unos y ya
    como cual cuales cuando cuanta cuantas cuanto cuantos donde quien quienes
    debe deben llevan lleva ponemos poner tenemos tener tiene tienen usa usamos usan usar
    an and are at be by can do does for from has have how in is it must of on or our should that the their there
    this to us use used uses we what when where which who whose with
  ) |> MapSet.new()

  @spec same?(String.t(), String.t(), {[number()], [number()]} | nil, number()) :: boolean()
  def same?(a, b, vectors \\ nil, threshold \\ 0.9) do
    terms_a = terms(a)
    terms_b = terms(b)

    cond do
      # Same content words: the same question in the same language.
      terms_a == terms_b ->
        Facts.same?(a, b)

      # No word in common and the vectors say the same thing: the same question
      # in another language (ADR-036). Zone letters, materials and negations
      # still have to agree.
      vectors != nil and MapSet.disjoint?(terms_a, terms_b) ->
        same_meaning?(vectors, threshold) and Facts.same?(a, b) and same_zone_letters?(a, b)

      true ->
        false
    end
  end

  defp same_meaning?({va, vb}, threshold) do
    Enum.zip_reduce(va, vb, 0.0, fn x, y, acc -> acc + x * y end) >= threshold
  end

  # "zona A" and "zone B" are different questions even across languages: Facts
  # only compares figures and negations, so the zone letter is checked here.
  @zone ~r/(?:zona|zone|area|área)\s+([A-Z])(?![\p{L}\p{N}])/iu

  defp same_zone_letters?(a, b) do
    letters(a) == letters(b)
  end

  defp letters(text) do
    @zone |> Regex.scan(text, capture: :all_but_first) |> Enum.map(&List.first/1) |> Enum.sort()
  end

  defp terms(question) do
    question
    |> :unicode.characters_to_nfd_binary()
    |> then(&Regex.replace(~r/\p{M}/u, &1, ""))
    |> then(&Regex.split(~r/[^\p{L}\p{N}]+/u, &1, trim: true))
    |> Enum.with_index()
    |> MapSet.new(&term/1)
    |> MapSet.delete(nil)
  end

  # A capital letter on its own names something ("zone A"): it is not the article or preposition.
  defp term({word, i}) do
    lower = String.downcase(word)

    cond do
      i > 0 and String.length(word) == 1 and word != lower -> word
      MapSet.member?(@framing, lower) -> nil
      true -> stem(lower)
    end
  end

  defp stem(word) do
    if String.length(word) > 3,
      do: word |> String.replace(~r/s$/, "") |> String.replace(~r/e$/, ""),
      else: word
  end
end

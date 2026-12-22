defmodule Tejente.Knowledge.Shared.Domain.Facts do
  @moduledoc """
  Embeddings score "60 days" and "30 days" as nearly the same text. Before
  treating two statements as one, their figures and negations must agree
  (ADR-028).
  """

  @number ~r/[0-9]+(?:[.,][0-9]+)*/
  @negation ~r/(?<!\p{L})(no|ni|nunca|tampoco|sin|not|never|nor|without)(?!\p{L})/iu

  @spec same?(String.t(), String.t()) :: boolean()
  def same?(a, b), do: key(a) == key(b)

  @doc "What `same?/2` compares: two statements are the same facts when their keys are equal."
  @spec key(String.t()) :: String.t()
  def key(text) do
    numbers = @number |> Regex.scan(text) |> Enum.map(fn [n] -> String.replace(n, ",", ".") end)
    negations = @negation |> Regex.scan(text) |> Enum.map(fn [n | _] -> String.downcase(n) end)
    Enum.join(Enum.sort(numbers) ++ Enum.sort(negations), "|")
  end
end

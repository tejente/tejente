defmodule Tejente.Knowledge.Shared.Infrastructure.HashingEmbedder do
  @moduledoc """
  Deterministic bag-of-words embedding, no network and no key: identical texts score 1.0 (same hash and
  normalisation). Meant for development, tests and an instance with no embedding provider yet; its size is
  `config :tejente_knowledge, :embedding_dimensions` and its model name says so, so the startup check (ADR-019)
  refuses to mix it with real vectors.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder
  alias Tejente.Shared.ReadGroup

  @impl true
  def model(_scope), do: "hashing-#{dimensions()}"

  @impl true
  def embed(_scope, texts, _input) do
    ReadGroup.external!("the embedder")

    {:ok, Enum.map(texts, &vector/1)}
  end

  @doc false
  def vector(text) do
    size = dimensions()

    counts =
      text
      |> String.downcase()
      |> then(&Regex.split(~r/[^\p{L}\p{N}]+/u, &1, trim: true))
      |> Enum.map(&bucket(&1, size))
      |> Enum.frequencies()

    v = for i <- 0..(size - 1), do: Map.get(counts, i, 0) * 1.0
    norm = :math.sqrt(Enum.reduce(v, 0.0, &(&1 * &1 + &2)))
    norm = if norm == 0.0, do: 1.0, else: norm
    Enum.map(v, &(&1 / norm))
  end

  defp bucket(word, size),
    do:
      word
      |> String.to_charlist()
      |> Enum.reduce(0, &rem(&2 * 31 + &1, 4_294_967_296))
      |> rem(size)

  defp dimensions, do: Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)
end

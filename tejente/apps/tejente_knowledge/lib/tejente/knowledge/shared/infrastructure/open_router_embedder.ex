defmodule Tejente.Knowledge.Shared.Infrastructure.OpenRouterEmbedder do
  @moduledoc """
  Embeddings through OpenRouter (AD4): unit vectors in the order of the texts, since the core
  compares them with a dot product; asks whether the texts are questions or content
  (`input_type`); long lists go in batches of 96. `detect_dimensions/0` finds the size of the
  model's vectors with one probe call (ADR-019).

  Every batch is metered with the network, the member and the API key of the scope (ADR-048).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.OpenRouter

  @batch 96

  @impl true
  def model(_scope), do: OpenRouter.config()[:embedding_model]

  @impl true
  def embed(scope, texts, input) do
    # a caller that embeds for something of its own names it (`embed_pointer`)
    operation = Scope.caller(scope)[:operation] || "embedding:" <> Atom.to_string(input)

    with {:ok, vectors} <- embed_raw(scope, texts, input, operation) do
      right_size(vectors)
    end
  end

  @doc "Whether an answer to `count` texts holds vectors that `embed/3` would accept."
  @spec usable(map(), pos_integer()) :: :ok | {:error, String.t()}
  def usable(json, count) do
    with {:ok, vectors} <- vectors(json, count),
         {:ok, _} <- right_size(vectors),
         do: :ok
  end

  # The database column has the size of `TEJENTE_EMBEDDING_DIMENSIONS` (fixed by the first migration): a model that
  # answers another size would fail on insert with an obscure error, so it is refused here with the way out.
  defp right_size(vectors) do
    expected = Application.get_env(:tejente_knowledge, :embedding_dimensions)

    case Enum.find(vectors, &(length(&1) != expected)) do
      nil ->
        {:ok, vectors}

      wrong ->
        {:error,
         "The embedding model returns #{length(wrong)}-dimensional vectors but the database holds #{expected} " <>
           "(TEJENTE_EMBEDDING_DIMENSIONS). Set TEJENTE_EMBEDDING_DIMENSIONS=#{length(wrong)} and recreate the database " <>
           "(the size is fixed by the first migration), or choose a model with #{expected} dimensions."}
    end
  end

  defp embed_raw(scope, texts, input, operation) do
    texts
    |> Enum.chunk_every(@batch)
    |> Enum.reduce_while({:ok, []}, fn chunk, {:ok, acc} ->
      case batch(scope, chunk, input, operation) do
        {:ok, vectors} -> {:cont, {:ok, acc ++ vectors}}
        error -> {:halt, error}
      end
    end)
  end

  defp batch(scope, texts, input, operation) do
    payload = %{
      model: model(scope),
      input: texts,
      input_type: Atom.to_string(input),
      encoding_format: "float"
    }

    with {:ok, json} <-
           OpenRouter.post(scope, "/embeddings", payload, 30_000,
             operation: operation,
             items: length(texts)
           ) do
      vectors(json, length(texts))
    end
  end

  # the unit vectors of an answer, in the order of the texts
  defp vectors(json, count) do
    with {:ok, data} <- data(json, count) do
      data |> Enum.sort_by(& &1["index"]) |> Enum.reduce_while({:ok, []}, &unit/2) |> reverse()
    end
  end

  defp data(%{"data" => data}, n) when is_list(data) and length(data) == n, do: {:ok, data}

  defp data(json, n),
    do: {:error, "OpenRouter returned #{length(json["data"] || [])} embeddings for #{n} texts"}

  defp unit(%{"embedding" => v}, {:ok, acc}) when is_list(v) do
    norm = :math.sqrt(Enum.reduce(v, 0.0, &(&1 * &1 + &2)))

    if norm == 0.0,
      do: {:halt, {:error, "OpenRouter returned a zero vector"}},
      else: {:cont, {:ok, [Enum.map(v, &(&1 / norm)) | acc]}}
  end

  defp unit(_data, _acc),
    do: {:halt, {:error, "OpenRouter did not return the embedding as numbers: use another model"}}

  defp reverse({:ok, vectors}), do: {:ok, Enum.reverse(vectors)}
  defp reverse(error), do: error

  @doc "The size of the model's vectors, found with one probe call."
  @spec detect_dimensions() :: {:ok, pos_integer()} | {:error, term()}
  def detect_dimensions do
    with {:ok, [vector]} <- embed_raw(nil, ["dimension probe"], :document, "embedding:probe"),
         do: {:ok, length(vector)}
  end
end

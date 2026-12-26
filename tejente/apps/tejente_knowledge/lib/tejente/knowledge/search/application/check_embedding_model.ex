defmodule Tejente.Knowledge.Search.Application.CheckEmbeddingModel do
  @moduledoc """
  check_embedding_model: hosts call it at startup and refuse to serve if it
  fails (ADR-019). Vectors of two
  models are never compared, so an index with vectors of another model than
  the embedder's must be reindexed (or the model restored) first. Nor is it
  served when the index takes vectors of another size than the configured one
  (EM3): nothing could be stored in it.

  Returns `:ok`, or `{:error, %DomainError{}}` with the code `:mixed_embedding_models`
  or `:wrong_embedding_dimensions`.
  """
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @doc "`dimensions` is the configured size of the vectors; without it only the model is checked."
  @spec run(Deps.t(), pos_integer() | nil) :: :ok | {:error, DomainError.t()}
  def run(%Deps{} = d, dimensions \\ nil) do
    with :ok <- same_size(dimensions, d.vectors.dimensions(d.scope)), do: same_model(d)
  end

  defp same_size(configured, stored) when nil in [configured, stored] or configured == stored,
    do: :ok

  defp same_size(configured, stored) do
    {:error,
     DomainError.new(
       :wrong_embedding_dimensions,
       "The database was created for vectors of #{stored} dimensions but TEJENTE_EMBEDDING_DIMENSIONS is " <>
         "#{configured}. Set it back to #{stored}, with the embedding model it was created for."
     )}
  end

  defp same_model(d) do
    model = d.embedder.model(d.scope)

    case Enum.reject(d.vectors.models(d.scope), &(&1 == model)) do
      [] ->
        :ok

      others ->
        {:error,
         DomainError.new(
           :mixed_embedding_models,
           "The index has vectors of #{Enum.join(others, ", ")} but the embedder is #{model}. " <>
             "Reindex or restore the model."
         )}
    end
  end
end

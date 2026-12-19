defmodule Tejente.Knowledge.Search.Application.CheckEmbeddingModel do
  @moduledoc """
  check_embedding_model: hosts call it at startup and refuse to serve if it
  fails (ADR-019). Vectors of two
  models are never compared, so an index with vectors of another model than
  the embedder's must be reindexed (or the model restored) first.

  Returns `:ok`, or `{:error, %DomainError{code: :mixed_embedding_models}}`.
  """
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t()) :: :ok | {:error, DomainError.t()}
  def run(%Deps{} = d) do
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

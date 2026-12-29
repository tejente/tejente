defmodule Tejente.Knowledge.Shared.Domain.Ports.VectorIndex do
  @moduledoc """
  Vectors of claims, gaps and pointers (`kind: :pointer`, SPRINT-027) with the embedding model that made them
  (ADR-019/022). Score = cosine similarity.

  A claim can own several rows (ADR-039): its own wording (`origin: :text`) and the
  phrasings generated for it (`origin: :alias`), all carrying `meta.claim_id`. Retrieval
  returns one hit per claim with its best score. `origins` defaults to `[:text]`, so a
  caller that does not ask for aliases never sees them.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type filter :: %{
          optional(:kinds) => [atom()],
          optional(:areas) => [String.t()],
          optional(:origins) => [atom()],
          optional(:ids) => [String.t()]
        }

  @type hit :: %{id: String.t(), score: float(), meta: map()}

  @doc """
  Inserts or replaces a row. `meta.model` is required; `meta.claim_id` and `meta.origin`
  default to the row id and `:text`.
  """
  @callback upsert(Tx.t(), id :: String.t(), vector :: [float()], meta :: map()) :: :ok

  @doc "Removes every row of an id: its own text row and the aliases pointing at it."
  @callback remove(Tx.t(), id :: String.t()) :: :ok

  @doc "Removes the alias rows of a claim, keeping its own text row."
  @callback remove_aliases(Tx.t(), claim_id :: String.t()) :: :ok

  @doc """
  Gives every row of a claim (its text and its phrasings) the area it moved to and the new version of
  the claim, so the phrasings indexed for the old one stay current (request 11).
  """
  @callback set_area(Tx.t(), claim_id :: String.t(), area :: String.t(), version :: pos_integer()) ::
              :ok

  @doc "Which of `ids` have a row in the index."
  @callback indexed(Scope.t(), ids :: [String.t()]) :: [String.t()]

  @doc """
  The `k` nearest claims, filtered; at most one hit per claim, its best score. With `ids` only those rows are
  compared, exactly (no approximate index), so a few rows are never lost among many.
  """
  @callback nearest(Scope.t(), vector :: [float()], k :: pos_integer(), filter()) :: [hit()]

  @doc "`nearest/4` of each of `vectors`, in their order and in one read. The filter takes no `ids`."
  @callback nearest_each(Scope.t(), vectors :: [[float()]], k :: pos_integer(), filter()) :: [
              [hit()]
            ]

  @doc "Embedding models present in the index of the whole instance (startup check); the scope only selects the adapter instance."
  @callback models(Scope.t()) :: [String.t()]

  @doc "The size of the vectors the index takes (startup check), or `nil` when it does not know it."
  @callback dimensions(Scope.t()) :: pos_integer() | nil
end

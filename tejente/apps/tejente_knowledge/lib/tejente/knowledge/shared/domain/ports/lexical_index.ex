defmodule Tejente.Knowledge.Shared.Domain.Ports.LexicalIndex do
  @moduledoc """
  Whole-word search ignoring case, accents and punctuation (ADR-022). Score = number of query words matched.

  A claim can own several rows (ADR-039): its own wording and the phrasings generated for
  it, all carrying `meta.claim_id`. The search returns one hit per claim with its best
  score; `origins` defaults to `[:text]`.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type filter :: %{
          optional(:kinds) => [atom()],
          optional(:areas) => [String.t()],
          optional(:origins) => [atom()]
        }

  @type hit :: %{id: String.t(), score: number(), meta: map()}

  @doc "Inserts or replaces a row; `meta.claim_id` and `meta.origin` default to the id and `:text`."
  @callback upsert(Tx.t(), id :: String.t(), text :: String.t(), meta :: map()) :: :ok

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

  @doc """
  The claim version its aliases were indexed for, or `nil` (ADR-039). It reads the alias
  rows themselves, so a marker row (a claim with nothing to index) counts as processed.
  """
  @callback alias_version(Scope.t(), claim_id :: String.t()) :: non_neg_integer() | nil

  @doc "The phrasings indexed for a claim, in order; the excerpt and the marker are not phrasings."
  @callback alias_questions(Scope.t(), claim_id :: String.t()) :: [String.t()]

  @doc """
  How many claims of `areas` (all when nil) carry an alias with words — a phrasing or the
  source excerpt — by area and by the visibility of the claim, sorted by both, so the caller
  keeps the groups an actor sees without loading a claim. A claim with only the marker does
  not count: nothing of it can match.
  """
  @callback claims_with_aliases(Scope.t(), areas :: [String.t()] | nil) :: [
              %{area: String.t(), visibility: String.t(), count: pos_integer()}
            ]

  @doc """
  `search/4` of each of `queries`, in their order, at once; empty without one. Postgres sends one read for each
  6 queries.
  """
  @callback search_each(Scope.t(), queries :: [String.t()], k :: pos_integer(), filter :: map()) ::
              [[hit()]]

  @doc "Up to `k` claims, filtered; at most one hit per claim, its best score."
  @callback search(Scope.t(), query :: String.t(), k :: pos_integer(), filter :: map()) :: [hit()]
end

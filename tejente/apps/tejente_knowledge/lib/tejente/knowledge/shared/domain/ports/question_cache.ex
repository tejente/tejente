defmodule Tejente.Knowledge.Shared.Domain.Ports.QuestionCache do
  @moduledoc """
  The phrasings of a claim version cached as questions (ADR-014).
  Since ADR-039 a claim keeps up to three: `explore answerable` shows the first, the alias
  indexer indexes all of them. The list is never empty.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "The cached phrasings, or nil."
  @callback get(Scope.t(), claim_id :: String.t(), version :: pos_integer()) :: [String.t()] | nil

  @doc """
  The cached phrasings of each `{claim_id, version}` that has any, in one read; empty without a read.
  """
  @callback get_many(Scope.t(), [{String.t(), pos_integer()}]) :: %{
              {String.t(), pos_integer()} => [String.t(), ...]
            }

  @doc "Caches the phrasings of a claim version."
  @callback save(
              Scope.t(),
              claim_id :: String.t(),
              version :: pos_integer(),
              questions :: [String.t()]
            ) :: :ok
end

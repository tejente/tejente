defmodule Tejente.Knowledge.Documents.Domain.DocumentStore do
  @moduledoc "Documents in custody. Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type document :: Tejente.Knowledge.Documents.Domain.Document.t()

  @doc "The document, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: document() | nil

  @doc "The documents among `ids` that exist, in no particular order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [document()]

  @doc "Documents, retired ones included, of an area or of every area, in insertion order."
  @callback list(Tx.reader(), %{optional(:area) => String.t() | nil}) :: [document()]

  @doc "Stores or replaces the document."
  @callback save(Tx.t(), document()) :: :ok
end

defmodule Tejente.Knowledge.Documents.Domain.DocumentStore do
  @moduledoc "Documents in custody. Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type document :: Tejente.Knowledge.Documents.Domain.Document.t()

  @doc "The document, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: document() | nil

  @doc "The documents among `ids` that exist, in no particular order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [document()]

  @doc """
  Documents, retired ones included, in insertion order: of an area, with a version that is this content of
  the vault or has this fingerprint, or active with their custody ended at this instant. A filter that is left out or nil is not applied.
  """
  @callback list(Tx.reader(), %{
              optional(:area) => String.t() | nil,
              optional(:vault_ref) => String.t() | nil,
              optional(:sha256) => String.t() | nil,
              optional(:retained_until) => DateTime.t() | nil
            }) :: [document()]

  @doc """
  A light row of each document that is not retired, of one area or of all, in insertion order (PF34). Its
  `description` and `downloads` are read only when the filter says `true` for them.
  """
  @callback list_rows(Tx.reader(), %{
              optional(:area) => String.t() | nil,
              optional(:description) => boolean(),
              optional(:downloads) => boolean()
            }) :: [Tejente.Knowledge.Documents.Domain.DocumentRow.t()]

  @doc "How many documents of `area` are active (AR4)."
  @callback count_active(Tx.reader(), area :: String.t()) :: non_neg_integer()

  @doc "Stores or replaces the document."
  @callback save(Tx.t(), document()) :: :ok
end

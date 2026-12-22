defmodule Tejente.Knowledge.Documents.Domain.FragmentStore do
  @moduledoc "The fragments of ingested documents (request 13). Reads with a `Tx` lock the rows."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type fragment :: Tejente.Knowledge.Documents.Domain.Fragment.t()

  @doc "Every fragment of a document, of every version, in version and position order."
  @callback list_document(Tx.reader(), document_id :: String.t()) :: [fragment()]

  @doc "The fragments of one version, by position."
  @callback list_version(Tx.reader(), document_id :: String.t(), version :: pos_integer()) ::
              [fragment()]

  @doc "Stores or replaces the fragments (the id is the document, the version and the position)."
  @callback save_all(Tx.t(), [fragment()]) :: :ok

  @doc "Removes every fragment of a document and returns them, so their vectors can go too."
  @callback delete_document(Tx.t(), document_id :: String.t()) :: [fragment()]

  @doc "The fragments with these ids (missing ones are left out)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [fragment()]

  @doc """
  Records that a claim was taken from a fragment, with the literal excerpt it was taken from (none
  for a link made without one). The same link twice is one, and keeps its first excerpt.
  """
  @callback link(
              Tx.t(),
              claim_id :: String.t(),
              fragment_id :: String.t(),
              excerpt :: String.t() | nil
            ) :: :ok

  @doc "The excerpt of each link of a claim: `%{fragment_id => excerpt | nil}`."
  @callback excerpts(Tx.reader(), claim_id :: String.t()) :: %{String.t() => String.t() | nil}

  @doc "The fragments a claim was taken from, by document, version and position."
  @callback linked(Tx.reader(), claim_id :: String.t()) :: [fragment()]

  @doc "The claims each fragment evidences: `%{fragment_id => [claim_id]}`."
  @callback claims_of(Tx.reader(), fragment_ids :: [String.t()]) :: %{String.t() => [String.t()]}

  @doc "Every fragment, of every version, whose text has one of these vector ids."
  @callback by_vector_ids(Tx.reader(), vector_ids :: [String.t()]) :: [fragment()]
end

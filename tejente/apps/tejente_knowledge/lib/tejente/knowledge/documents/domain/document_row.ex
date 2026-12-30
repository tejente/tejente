defmodule Tejente.Knowledge.Documents.Domain.DocumentRow do
  @moduledoc """
  A document as a list reads it to decide who sees it, whether it passes the filters and where it goes in
  the order, without loading it (PF34). It is not a `Document`: a field it does not hold raises instead of
  reading empty, and `description` and `downloads` are `%NotLoaded{}` unless asked for. Every
  field is that of the document, so the rules of `Document` read a row as they read a document: `status`,
  `restricted`, `depositor` and `share_with` (each with its end) say who sees it.
  """
  alias Tejente.Knowledge.Shared.Domain.NotLoaded

  @fields [
    :id,
    :area,
    :title,
    :depositor,
    :status,
    :restricted,
    :share_with,
    :retain_until,
    :tags,
    :versions
  ]

  @enforce_keys @fields
  defstruct @fields ++ [description: %NotLoaded{}, downloads: %NotLoaded{}]

  @type t :: %__MODULE__{}

  @doc "The row of a document, with its `:description` and `:downloads` when `with` names them."
  @spec of(Tejente.Knowledge.Documents.Domain.Document.t(), keyword() | map()) :: t()
  def of(document, with) do
    asked = for field <- [:description, :downloads], with[field] == true, do: field
    struct!(__MODULE__, Map.take(document, @fields ++ asked))
  end
end

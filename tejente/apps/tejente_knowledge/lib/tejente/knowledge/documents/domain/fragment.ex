defmodule Tejente.Knowledge.Documents.Domain.Fragment do
  @moduledoc """
  A piece of the literal text of one version of an ingested document (request 13, EV2): evidence,
  never an affirmation. It is the segment the extractor read, so the claims taken from a segment
  point to the fragment at the same `position`. When the reader gives pages it is one page's part of
  a segment, never more, and `page` is the position of that page in the file (ADR-098).

  `vector_id` names the embedding row: it depends on the document and on the text only, so a new
  version that keeps a paragraph keeps its vector and embeds only what changed (EV3). Pure.
  """
  @enforce_keys [:id, :document_id, :version, :position, :area, :text, :text_hash]
  defstruct [
    :id,
    :document_id,
    :version,
    :version_sha256,
    :position,
    :area,
    :text,
    :text_hash,
    :vector_id,
    :page
  ]

  @type t :: %__MODULE__{}

  @doc "The fragment of `text` at `position` of one version of a document."
  @spec build(
          map(),
          pos_integer(),
          String.t(),
          non_neg_integer(),
          String.t(),
          pos_integer() | nil
        ) ::
          t()
  def build(%{id: document_id, area: area}, version, version_sha256, position, text, page \\ nil) do
    hash = text_hash(text)

    %__MODULE__{
      id: "#{document_id}:v#{version}:#{position}",
      document_id: document_id,
      version: version,
      version_sha256: version_sha256,
      position: position,
      area: area,
      text: text,
      text_hash: hash,
      vector_id: vector_id(document_id, hash),
      page: page
    }
  end

  @doc "SHA-256 of the text, hex."
  @spec text_hash(String.t()) :: String.t()
  def text_hash(text), do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)

  @doc "The id of the embedding row of a text of a document."
  @spec vector_id(String.t(), String.t()) :: String.t()
  def vector_id(document_id, text_hash), do: "fragment:#{document_id}:#{text_hash}"
end

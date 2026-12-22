defmodule Tejente.Knowledge.Documents.Application.IndexFragments do
  @moduledoc """
  Keeps the literal text of an ingested document as searchable evidence (request 13, EV2–EV3).
  `run/3` takes the segments an import job has just cut (the same pieces the extractor reads), makes
  one fragment of each (one of each part of a segment, when the reader gave pages) for one version of
  the document and embeds them.

  A fragment whose text the document already had in another version, or earlier in this one, keeps
  its vector: only new text is embedded (EV3). A document that is only shared is never ingested, so
  it never reaches this module and costs nothing. Embedding happens before the transaction, never
  while locks are held, and its cost is attributed to the import by the scope's caller (AI7).

  Returns `{:ok, %{fragments, embedded}}`, or `:skipped` when the network keeps no evidence.
  """
  alias Tejente.Knowledge.Documents.Domain.{Document, Fragment}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @spec run(Deps.t(), map(), pos_integer() | nil, [map()]) ::
          {:ok, %{fragments: non_neg_integer(), embedded: non_neg_integer()}} | :skipped
  def run(%Deps{} = d, %{document_id: document_id}, version, segments)
      when is_binary(document_id) do
    with true <- d.config.evidence_index,
         %Document{} = document <- d.documents.get(d.scope, document_id),
         %{sha256: sha, number: number} <- Document.version(document, version) do
      index(d, document, number, sha, segments)
    else
      _ -> :skipped
    end
  end

  def run(_d, _job, _version, _segments), do: :skipped

  defp index(d, document, number, sha, segments) do
    fragments =
      segments
      |> Enum.flat_map(&parts/1)
      |> Enum.with_index()
      |> Enum.map(fn {part, position} ->
        Fragment.build(document, number, sha, position, part.text, part[:page])
      end)

    known = d.scope |> d.fragments.list_document(document.id) |> MapSet.new(& &1.vector_id)

    fresh =
      fragments
      |> Enum.reject(&MapSet.member?(known, &1.vector_id))
      |> Enum.uniq_by(& &1.vector_id)

    vectors = embed(d, fresh)
    model = d.embedder.model(d.scope)

    d.uow.in_area(d.scope, document.area, fn tx ->
      for {fragment, vector} <- Enum.zip(fresh, vectors) do
        :ok =
          d.vectors.upsert(tx, fragment.vector_id, vector, %{
            kind: :fragment,
            area: document.area,
            model: model,
            document_id: document.id
          })
      end

      :ok = d.fragments.save_all(tx, fragments)
    end)

    {:ok, %{fragments: length(fragments), embedded: length(fresh)}}
  end

  @doc """
  What becomes a fragment of a segment, in order: each of its parts (one page's text) when the reader
  gave pages, else the whole segment (ADR-098).
  """
  @spec parts(map()) :: [map()]
  def parts(%{parts: parts}), do: parts
  def parts(segment), do: [segment]

  defp embed(_d, []), do: []
  defp embed(d, fresh), do: Context.embed!(d, Enum.map(fresh, & &1.text), :document)
end

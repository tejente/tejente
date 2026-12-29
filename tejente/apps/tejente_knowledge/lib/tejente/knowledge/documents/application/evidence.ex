defmodule Tejente.Knowledge.Documents.Application.Evidence do
  @moduledoc """
  Fragments as the network shows them (request 13): literal text of a document, never an
  affirmation. Every fragment read through here is labelled `kind: "evidence"`, says which
  document and version it comes from, the hash of that version, its position (and its page, when the
  document has pages), and that nobody has
  approved it. The reader must be able to see the document: the area, and who it was shared with.
  """
  alias Tejente.Knowledge.Documents.Application.Source
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @notice "Literal text of a document, not an approved claim: nobody has said it is still true. " <>
            "Cite it as the text of that document and version, never as the company's affirmation."

  @doc "The evidence of a claim: the fragments it was taken from that the actor may read."
  @spec for_claim(Deps.t(), map(), String.t()) :: [map()]
  def for_claim(%Deps{} = d, actor, claim_id) do
    d.scope
    |> d.fragments.linked(claim_id)
    |> readable(d, actor)
  end

  @doc """
  The text of documents that comes closest to a question no claim answers (EV6): at most `limit`
  fragments, nearest first, each of the latest version of an active document the actor may read,
  and at least `weak_threshold` close in meaning. One per text: a paragraph that several versions
  share is offered once, as the latest version has it.
  """
  @spec answering(Deps.t(), map(), [float()], [String.t()] | nil, pos_integer()) :: [map()]
  def answering(%Deps{} = d, actor, vector, areas, limit) do
    areas = Context.readable_areas(d, actor, areas)

    if d.config.evidence_index and areas != [] do
      filter = if areas, do: %{kinds: [:fragment], areas: areas}, else: %{kinds: [:fragment]}
      hits = d.vectors.nearest(d.scope, vector, limit * 4, filter)
      scores = Map.new(hits, &{&1.id, &1.score})

      found =
        hits
        |> Enum.filter(&(&1.score >= d.config.weak_threshold))
        |> Enum.map(& &1.id)
        |> then(&d.fragments.by_vector_ids(d.scope, &1))

      documents = documents(d, found)

      found
      |> Enum.filter(&current?(documents, &1))
      |> vigent(d)
      |> Enum.uniq_by(& &1.vector_id)
      |> visible(d, actor, documents)
      |> Enum.sort_by(&scores[&1.vector_id], :desc)
      |> Enum.take(limit)
      |> Enum.map(&Map.put(present(&1, documents), :score, Float.round(scores[&1.vector_id], 4)))
    else
      []
    end
  end

  # The evidence takes the state of what it evidences (EV8): a fragment whose every claim is
  # disputed, expired, archived, rejected or historical stops answering. A fragment no claim was
  # taken from stays: it is text nobody has turned into an affirmation yet. A claim still in review
  # or doubted (`suspect`) keeps its evidence.
  @vigent [:proposed, :active, :suspect]

  defp vigent(fragments, d) do
    links = d.fragments.claims_of(d.scope, Enum.map(fragments, & &1.id))
    ids = links |> Map.values() |> List.flatten() |> Enum.uniq()
    states = d.claims.get_many(d.scope, ids) |> Map.new(&{&1.id, &1.state})

    Enum.filter(fragments, fn f ->
      case Map.get(links, f.id, []) do
        [] -> true
        claim_ids -> Enum.any?(claim_ids, &(states[&1] in @vigent))
      end
    end)
  end

  # The documents of the fragments, by id, read once for all of them.
  defp documents(d, fragments) do
    ids = fragments |> Enum.map(& &1.document_id) |> Enum.uniq()
    d.documents.get_many(d.scope, ids) |> Map.new(&{&1.id, &1})
  end

  # The latest version of a document that is still in custody.
  defp current?(documents, fragment) do
    case documents[fragment.document_id] do
      %{status: :active} = document -> Document.latest(document).number == fragment.version
      _ -> false
    end
  end

  @doc "Keeps the fragments of documents the actor may read and presents them."
  @spec readable([map()], Deps.t(), map()) :: [map()]
  def readable(fragments, %Deps{} = d, actor) do
    documents = documents(d, fragments)
    fragments |> visible(d, actor, documents) |> Enum.map(&present(&1, documents))
  end

  @doc "Keeps the fragments of documents the actor may read."
  @spec visible([map()], Deps.t(), map()) :: [map()]
  def visible(fragments, %Deps{} = d, actor),
    do: visible(fragments, d, actor, documents(d, fragments))

  defp visible(fragments, d, actor, documents) do
    # decided once for each document and area, however many fragments of it there are
    read =
      fragments
      |> Enum.uniq_by(&{&1.area, &1.document_id})
      |> Map.new(fn %{area: area, document_id: id} ->
        document = documents[id]

        {{area, id},
         Context.can_see_area?(d, actor, area) and document != nil and
           Source.readable_document?(d, actor, document)}
      end)

    Enum.filter(fragments, &read[{&1.area, &1.document_id}])
  end

  # A fragment as an answer shows it.
  defp present(fragment, documents) do
    document = documents[fragment.document_id]

    page = if fragment.page, do: %{page: fragment.page}, else: %{}

    %{
      kind: "evidence",
      status: "unapproved",
      fragment_id: fragment.id,
      text: fragment.text,
      document:
        Map.merge(page, %{
          id: fragment.document_id,
          title: document && document.title,
          version: fragment.version,
          sha256: fragment.version_sha256,
          position: fragment.position,
          area: fragment.area
        }),
      notice: @notice
    }
  end
end

defmodule Tejente.Knowledge.Pending.Application.Sources.Document do
  @moduledoc "The documents in custody addressed to the actor that this key has not downloaded (CU15)."
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Documents.Application.PendingDocuments
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Pending.Application.PendingSource
  alias Tejente.Knowledge.Pending.Domain.Item

  @impl true
  def type, do: :document

  @impl true
  def permission, do: "knowledge.document.read"

  @impl true
  def events, do: ~w(DocumentDeposited DocumentShared DocumentDownloaded DocumentRetired)

  # A share with an end stops addressing by the clock alone, with no event.
  @impl true
  def next_change(d, q),
    do:
      d
      |> PendingDocuments.waiting(q.actor, q.key)
      |> Enum.map(&Document.next_share_end(&1, q.now))
      |> Enum.reject(&is_nil/1)
      |> Enum.min(DateTime, fn -> nil end)

  @impl true
  def items(d, q, only) do
    for document <- waiting(d, q, only) do
      %Item{
        type: :document,
        id: document.id,
        area: document.area,
        since: Document.latest(document).at,
        urgency: :normal,
        raw: document
      }
    end
  end

  defp waiting(d, q, :all), do: PendingDocuments.waiting(d, q.actor, q.key)

  defp waiting(d, q, items) do
    documents =
      for %{id: id} <- items, document = d.documents.get(d.scope, id), document, do: document

    PendingDocuments.of(d, q.actor, q.key, documents)
  end

  @impl true
  def present(_d, _q, items) do
    for %{raw: document} = item <- items do
      %{
        item
        | summary: PendingSource.line(document.title),
          view: %{label: :document, text: document.title, open: {:document, document.id}},
          closes_with: PendingSource.closes("custody", "get", %{"documentId" => item.id}, [])
      }
    end
  end
end

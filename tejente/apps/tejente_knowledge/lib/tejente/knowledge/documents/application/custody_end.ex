defmodule Tejente.Knowledge.Documents.Application.CustodyEnd do
  @moduledoc false
  # Ending a custody (CU5, CU7): the record stays; the bytes go only when nothing else points at
  # them, because the vault keeps one copy per content. The check and the shred happen under the
  # vault lock, which whoever records a content it has just stored also takes, to see that it is still
  # there (`VaultStore`), so a content stored at the same moment is not lost.
  alias Tejente.Knowledge.Documents.Application.Notices
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Storage, VaultStore}
  alias Tejente.Knowledge.Shared.Domain.Tx

  def vault_lock, do: VaultStore.lock()

  @doc "Retires `document` (already read under the lock) and shreds what nothing else holds."
  def retire(%Context{deps: d, actor: actor} = ctx, tx, document) do
    retired = Document.retire(document, actor.id, Context.now(d))
    :ok = d.documents.save(tx, retired)

    event =
      Context.emit(ctx, tx, "DocumentRetired", "document:#{document.id}", document.area, %{})

    Notices.tell(ctx, tx, event, document, Notices.recipients(document, Context.now(d)))
    drop_evidence(d, tx, document)
    # the parts of an upload of a new version of it that was never completed (AD9)
    :ok = d.vault.stage_drop_document(d.scope, document.id)

    for ref <- document.versions |> Enum.map(& &1.vault_ref) |> Enum.uniq(),
        not held?(d, tx, ref, document.id) do
      :ok = d.vault.shred(d.scope, ref)
      :ok = Storage.forget(d, tx, ref)
    end

    retired
  end

  # The evidence goes with the custody: its text and vectors leave the search at once (EV8).
  # The claims taken from the document are not touched; the original stays in the record.
  defp drop_evidence(d, tx, document) do
    for fragment <- d.fragments.delete_document(tx, document.id),
        vector_id <- [fragment.vector_id] |> Enum.uniq(),
        do: :ok = d.vectors.remove(tx, vector_id)

    :ok
  end

  @doc """
  What the records say of a content of the vault (AD11, AD12): `:held` while something points at it, as a
  retirement would find it; `:retired` when nothing does and a retired document had it; `:unknown` otherwise.
  """
  @spec custody_of(Deps.t(), Tx.reader(), String.t()) :: :held | :retired | :unknown
  def custody_of(d, reader, ref) do
    {active, retired} =
      d.documents.list(reader, %{})
      |> Enum.filter(&has?(&1, ref))
      |> Enum.split_with(&(&1.status == :active))

    cond do
      active != [] or held_elsewhere?(d, ref, Enum.map(retired, & &1.id)) -> :held
      retired != [] -> :retired
      true -> :unknown
    end
  end

  defp held?(d, tx, ref, document_id),
    do: other_document?(d, tx, ref, document_id) or held_elsewhere?(d, ref, [document_id])

  # what keeps a content that is not a document: a claim, an import or a file kept with no document
  defp held_elsewhere?(d, ref, retired_ids) do
    claim_source?(d, ref, retired_ids) or
      Enum.any?(d.imports.runnable(d.scope), &(&1.vault_ref == ref)) or
      Enum.any?(d.events.read(d.scope, %{stream: "vault:" <> ref}))
  end

  defp other_document?(d, tx, ref, document_id) do
    Enum.any?(d.documents.list(tx, %{}), fn other ->
      other.id != document_id and other.status == :active and has?(other, ref)
    end)
  end

  defp has?(document, ref), do: Enum.any?(document.versions, &(&1.vault_ref == ref))

  # A claim taken from a retired document loses its copy with it; any other evidence keeps it.
  defp claim_source?(d, ref, retired_ids) do
    Enum.any?(d.claims.list(d.scope, %{}), fn claim ->
      claim.source[:vault_ref] == ref and claim.source[:document_id] not in retired_ids
    end)
  end
end

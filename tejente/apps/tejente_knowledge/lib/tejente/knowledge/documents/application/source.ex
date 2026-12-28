defmodule Tejente.Knowledge.Documents.Application.Source do
  @moduledoc """
  A document in custody as the source of an import (CU9): the actor must see it, and the reader
  must take its type. An empty or generic type is told by the extension.
  """
  alias Tejente.Knowledge.Documents.Application.Access
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, ReadingError, VaultRead}
  alias Tejente.Knowledge.Shared.Domain.{FileTypes, VaultReadError}

  @doc "`%{file: %{content, name, media_type}, version}`; raises when it cannot be used."
  def read!(%Deps{} = d, actor, id, number) do
    {document, _viewer} = Access.visible!(d, actor, id)

    version =
      Document.version(document, number) ||
        Context.fail!(:not_found, "Document #{id} has no version #{number}")

    if Document.link?(version),
      do:
        Context.fail!(
          :link_not_ingestable,
          "A link is an address kept to be shared: it has no text to ingest"
        )

    types = d.reader.types()
    media_type = FileTypes.resolve(types, version.media_type, version.name)

    unless List.keymember?(types, media_type, 0),
      do: raise(ReadingError.new({:unsupported_media_type, media_type}))

    if version.size > d.config.ingest_max_bytes,
      do:
        Context.fail!(
          :file_too_large,
          "ingest reads files of at most #{d.config.ingest_max_bytes} bytes and this one has " <>
            "#{version.size}: it stays in custody and can be downloaded"
        )

    stored = kept!(d, version.vault_ref)

    file = %{content: stored.content, name: version.name, media_type: media_type}
    %{file: file, version: version.number}
  end

  defp kept!(d, ref) do
    case d.vault.get(d.scope, ref) do
      nil ->
        VaultRead.missing(d.vault, d.scope, ref)
        unreadable!()

      stored ->
        stored
    end
  rescue
    error in VaultReadError ->
      VaultRead.failed(d.scope, error)
      unreadable!()
  end

  defp unreadable!, do: Context.fail!(:content_unavailable, "The stored file cannot be read")

  @doc "Whether the actor may download the document a claim was taken from (CU9)."
  def readable?(%Deps{} = d, actor, id) do
    case d.documents.get(d.scope, id) do
      nil -> false
      document -> readable_document?(d, actor, document)
    end
  end

  @doc "`readable?/3` of a document that was already read."
  def readable_document?(%Deps{} = d, actor, %Document{} = document),
    do: Document.visible?(document, Access.viewer(d, actor, document.area))
end

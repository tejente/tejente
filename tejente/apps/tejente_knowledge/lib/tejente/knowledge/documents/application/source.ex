defmodule Tejente.Knowledge.Documents.Application.Source do
  @moduledoc """
  A document in custody as the source of an import (CU9): the actor must see it, and only text
  and Markdown can be read.
  """
  alias Tejente.Knowledge.Documents.Application.Access
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @readable ~w(text/plain text/markdown)

  @doc "`%{file: %{content, name, media_type}, version}`; raises when it cannot be used."
  def read!(%Deps{} = d, actor, id, number) do
    {document, _viewer} = Access.visible!(d, actor, id)

    version =
      Document.version(document, number) ||
        Context.fail!(:not_found, "Document #{id} has no version #{number}")

    if version.media_type not in @readable,
      do: Context.fail!(:unsupported_media_type, "Only text and Markdown can be ingested")

    stored =
      d.vault.get(d.scope, version.vault_ref) ||
        Context.fail!(:content_unavailable, "The stored file cannot be read")

    file = %{content: stored.content, name: version.name, media_type: version.media_type}
    %{file: file, version: version.number}
  end

  @doc "Whether the actor may download the document a claim was taken from (CU9)."
  def readable?(%Deps{} = d, actor, id) do
    case d.documents.get(d.scope, id) do
      nil -> false
      document -> Document.visible?(document, Access.viewer(d, actor, document.area))
    end
  end
end

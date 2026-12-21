defmodule Tejente.Knowledge.Documents.Application.Access do
  @moduledoc false
  # What every custody use case needs: who is looking, the document they may see, the recipients
  # they may name and how a document is shown to them.
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @role ~r/^role:[a-z0-9][a-z0-9-]*$/

  @doc "The actor as the document rules see it, for `area`."
  defdelegate viewer(d, actor, area), to: Tejente.Knowledge.Documents.Application.Viewer, as: :of

  @doc "`{document, viewer}` if the actor may see it; what they may not see does not exist."
  def visible!(%Deps{} = d, actor, id, reader \\ nil) do
    with %Document{} = document <- d.documents.get(reader || d.scope, id),
         viewer = viewer(d, actor, document.area),
         true <- Document.visible?(document, viewer) do
      {document, viewer}
    else
      _ -> Context.fail!(:not_found, "Document #{id} not found")
    end
  end

  def manage!(document, viewer) do
    if Document.manages?(document, viewer),
      do: :ok,
      else:
        Context.fail!(:forbidden, "Only the depositor or the area owner may change this document")
  end

  @doc """
  Entries for the recipients given: roles or actor ids of this network. Naming somebody who
  does not see the area takes the authority of its owner (CU4).
  """
  def recipients(%Deps{} = d, viewer, area_id, names, until) do
    for to <- Enum.uniq(names || []) do
      outside? = outside?(d, area_id, to)

      if outside? and not viewer.owner?,
        do: Context.fail!(:forbidden, "Sharing outside area #{area_id} needs its owner")

      %{to: to, until: until, outside?: outside?}
    end
  end

  defp outside?(d, area_id, "role:" <> _ = role) do
    if not Regex.match?(@role, role), do: unknown!(role)
    visibility = Context.must_area(d, area_id).policy.default_visibility
    visibility not in ["public", "internal", role]
  end

  defp outside?(d, area_id, actor_id) do
    case Context.resolve(d, actor_id) do
      nil -> unknown!(actor_id)
      actor -> not Context.can_see_area?(d, actor, area_id)
    end
  end

  defp unknown!(name),
    do: Context.fail!(:unknown_recipient, "#{name} is not a role or a member of this network")

  @doc "Which key is calling: its name and id (`web` from a screen)."
  def key(opts) do
    name = Map.get(opts, :key, "web")
    %{name: name, id: Map.get(opts, :key_id, name)}
  end

  @doc "A document as the tools and screens show it."
  def present(%Document{} = document, viewer, key) do
    version = Document.latest(document)

    Context.compact(%{
      document_id: document.id,
      area: document.area,
      title: document.title,
      description: document.description,
      link: if(Document.link?(version), do: true),
      tags: document.tags,
      status: document.status,
      depositor: document.depositor,
      restricted: document.restricted,
      share_with: Enum.map(document.share_with, &Context.compact(Map.take(&1, [:to, :until]))),
      retain_until: document.retain_until,
      version: version.number,
      name: version.name,
      media_type: version.media_type,
      size: version.size,
      sha256: version.sha256,
      deposited_by: version.by,
      key: version.key,
      deposited_at: version.at,
      unread: Document.pending?(document, viewer, key)
    })
  end
end

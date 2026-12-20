defmodule Tejente.Knowledge.Documents.Application.Deposit do
  @moduledoc """
  CU1: keeps a file without reading it. `cmd`: `request_id`, `area`, `title`, `tags`, exactly one
  of `text` or `file` (`%{content, name, media_type}`), `name`, `document_id` (a new version),
  `share_with`, `share_until` and `retain_until`. `opts`: `key`, the name of the API key (CU14).

  `prepare/3` checks everything that can be checked before the bytes arrive (upload link, CU13).

  Returns `{:ok, %{document_id, version, sha256, existing}}`.
  """
  alias Tejente.Knowledge.Documents.Application.{Access, CustodyEnd, Limits, Notices}
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> deposit(d, actor_id, cmd, Access.key(opts)) end)

  @doc "Refuses now what would be refused with the bytes: area, permissions, recipients and limits."
  @spec prepare(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def prepare(%Deps{} = d, actor_id, cmd) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      :ok = Context.writable!(d)
      area = area!(d, actor, cmd)
      _ = target(d, actor, cmd, d.scope)
      viewer = Access.viewer(d, actor, area.id)
      _ = Access.recipients(d, viewer, area.id, cmd[:share_with], cmd[:share_until])
      :ok = Limits.check!(d.config, area, cmd.name, cmd.media_type, cmd.size)
      %{area: area.id}
    end)
  end

  defp deposit(d, actor_id, cmd, key) do
    idempotency = Context.idempotency_key("custody_deposit", cmd.request_id)

    case d.idempotency.get(d.scope, idempotency) do
      nil -> new_deposit(d, actor_id, cmd, key, idempotency)
      previous -> previous
    end
  end

  defp new_deposit(d, actor_id, cmd, key, idempotency) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    content = content!(cmd)
    area = area!(d, actor, cmd)
    # refused before anything is stored
    _ = target(d, actor, cmd, d.scope)

    :ok =
      Limits.check!(d.config, area, content.name, content.media_type, byte_size(content.content))

    stored = store(d, area, content)

    attrs = %{
      name: content.name,
      media_type: content.media_type,
      size: byte_size(content.content)
    }

    result = commit(d, actor, area, cmd, key, idempotency, stored, attrs)

    # again after committing: a retirement of the same content may have shredded it meanwhile
    _ = store(d, area, content)
    result
  end

  @doc false
  # The record of a stored file, in one transaction with the idempotency of the request: what a deposit and the
  # completion of a file sent in parts (`CompleteUpload`) have in common. `file`: `name`, `media_type`, `size`.
  def commit(d, actor, area, cmd, key, idempotency, stored, file) do
    ctx = Context.new(d, actor)

    d.uow.in_areas(d.scope, [area.id, CustodyEnd.vault_lock()], fn tx ->
      attrs = %{
        sha256: stored.fingerprint,
        size: file.size,
        media_type: file.media_type,
        name: file.name,
        vault_ref: stored.ref,
        by: actor.id,
        key: key.name,
        key_id: key.id,
        at: Context.now(d)
      }

      result = record(ctx, tx, area, cmd, attrs)
      :ok = d.idempotency.save(tx, idempotency, result)
      result
    end)
  end

  defp record(%Context{deps: d, actor: actor} = ctx, tx, area, cmd, attrs) do
    {document, viewer} =
      target(d, actor, cmd, tx) || same_content(d, actor, area.id, attrs.sha256, tx) ||
        {fresh(d, actor, area, cmd, attrs), Access.viewer(d, actor, area.id)}

    {with_version, version, existing?} = Document.add_version(document, attrs)
    shared = share(d, with_version, viewer, cmd)
    :ok = d.documents.save(tx, shared)

    if not existing? do
      event =
        Context.emit(ctx, tx, "DocumentDeposited", "document:#{document.id}", area.id, %{
          version: version.number,
          sha256: version.sha256
        })

      Notices.tell(ctx, tx, event, shared, Notices.recipients(shared, Context.now(d)))
    end

    %{
      document_id: document.id,
      version: version.number,
      sha256: version.sha256,
      existing: existing?
    }
  end

  defp share(d, document, viewer, cmd) do
    case Access.recipients(d, viewer, document.area, cmd[:share_with], cmd[:share_until]) do
      [] ->
        document

      entries ->
        Access.manage!(document, viewer)
        Document.share(document, entries)
    end
  end

  # The document a `document_id` names, if the actor may add a version to it.
  defp target(d, actor, %{document_id: id} = cmd, reader) when is_binary(id) do
    {document, viewer} = Access.visible!(d, actor, id, reader)

    if cmd[:area] && cmd.area != document.area,
      do: Context.fail!(:invalid_input, "Document #{id} is in area #{document.area}")

    Access.manage!(document, viewer)
    {document, viewer}
  end

  defp target(_d, _actor, _cmd, _reader), do: nil

  # The same content in the same area is the same document, for who can see it.
  defp same_content(d, actor, area, sha256, tx) do
    viewer = Access.viewer(d, actor, area)

    d.documents.list(tx, %{area: area})
    |> Enum.find(&(Document.visible?(&1, viewer) and Document.latest(&1).sha256 == sha256))
    |> case do
      nil -> nil
      document -> {document, viewer}
    end
  end

  defp fresh(d, actor, area, cmd, attrs) do
    %Document{
      id: Context.next_id(d, "document"),
      area: area.id,
      title: title(cmd) || attrs.name,
      tags: cmd[:tags] || [],
      depositor: actor.id,
      retain_until: cmd[:retain_until]
    }
  end

  defp title(cmd) do
    case String.trim(cmd[:title] || "") do
      "" -> nil
      title -> title
    end
  end

  defp area!(d, actor, cmd) do
    id = cmd[:area] || area_of(d, cmd[:document_id])

    if !id || !Context.can_see_area?(d, actor, id),
      do: Context.fail!(:area_not_found, "Area #{id} not found")

    area = Context.must_area(d, id)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :propose)
    area
  end

  defp area_of(_d, nil), do: nil

  defp area_of(d, document_id) do
    case d.documents.get(d.scope, document_id) do
      nil -> nil
      document -> document.area
    end
  end

  defp content!(cmd) do
    case {cmd[:text], cmd[:file]} do
      {text, nil} when is_binary(text) and text != "" ->
        name = cmd[:name] || "#{title(cmd) || "document"}.md"
        %{content: text, name: name, media_type: text_type(name)}

      {nil, %{content: _} = file} ->
        file

      _ ->
        Context.fail!(:content_required, "Send either text or file")
    end
  end

  defp text_type(name),
    do:
      if(String.ends_with?(String.downcase(name), ".md"), do: "text/markdown", else: "text/plain")

  @doc false
  def vault_meta(area, name, media_type) do
    %{
      name: name,
      media_type: media_type,
      area: area.id,
      visibility: area.policy.default_visibility,
      retain_until: nil
    }
  end

  # Outside the transaction: the vault is content-addressed, so a retry is harmless (ADR-009).
  defp store(d, area, content) do
    meta = vault_meta(area, content.name, content.media_type)

    case d.vault.put(d.scope, content.content, meta) do
      {:ok, stored} -> stored
      {:error, _} -> Context.fail!(:vault_unavailable, "This server cannot keep files now")
    end
  end
end

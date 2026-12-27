defmodule Tejente.Knowledge.Documents.Application.Deposit do
  @moduledoc """
  CU1: keeps a file without reading it. `cmd`: `request_id`, `area`, `title`, `description`, `tags`, exactly one
  of `text`, `file` (`%{content, name, media_type}`) or `url`, `name`, `document_id` (a new version),
  `share_with`, `share_until` and `retain_until`.

  CU26 (ADR-094): a `url` is kept as a version marked `link: true`, checked by `Domain.Address` and never
  requested; the file rules of an area do not apply to it. `opts`: `key`, the name of the API key (CU14).

  `prepare/3` checks everything that can be checked before the bytes arrive (upload link, CU13).

  Returns `{:ok, %{document_id, version, sha256, existing}}`.
  """
  alias Tejente.Knowledge.Documents.Application.{Access, CustodyEnd, Limits, Notices}
  alias Tejente.Knowledge.Documents.Domain.{Address, Document}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Storage, VaultStore}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @description_max 2000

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
      _ = description!(cmd)
      _ = target(d, actor, cmd, d.scope)
      viewer = Access.viewer(d, actor, area.id)
      _ = Access.recipients(d, viewer, area.id, cmd[:share_with], cmd[:share_until])
      :ok = Limits.check!(d.config, area, cmd.name, cmd.media_type, cmd.size)
      :ok = Storage.fits!(d, cmd)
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
    _ = description!(cmd)
    _ = target(d, actor, cmd, d.scope)

    # what an area limits is files: an address is at most 2000 characters (CU26)
    if !content[:link],
      do:
        Limits.check!(
          d.config,
          area,
          content.name,
          content.media_type,
          byte_size(content.content)
        )

    attrs =
      Map.merge(
        %{name: content.name, media_type: content.media_type, size: byte_size(content.content)},
        if(content[:link], do: %{link: true}, else: %{})
      )

    # outside the transaction: the vault is content-addressed, so a retry is harmless (ADR-009)
    meta = vault_meta(area, content.name, content.media_type)

    VaultStore.keep(
      fn -> VaultStore.put!(d, content.content, meta) end,
      &commit(d, actor, area, cmd, key, idempotency, &1, attrs)
    )
  end

  @doc false
  # The record of a stored file, in one transaction with the idempotency of the request: what a deposit and the
  # completion of a file sent in parts (`CompleteUpload`) have in common. `file`: `name`, `media_type`, `size`
  # and, optionally, `guard`: what the caller needs to hold at the moment of the record (CU31). `:content_gone`,
  # with nothing written, when the content is no longer in the vault (`VaultStore`).
  def commit(d, actor, area, cmd, key, idempotency, stored, file) do
    ctx = Context.new(d, actor)

    d.uow.in_areas(d.scope, [area.id, CustodyEnd.vault_lock()], fn tx ->
      :ok = Map.get(file, :guard, fn _tx -> :ok end).(tx)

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

      attrs = Map.merge(attrs, Map.take(file, [:link]))

      with %{} = result <- record(ctx, tx, area, cmd, attrs) do
        :ok = d.idempotency.save(tx, idempotency, result)
        result
      end
    end)
  end

  defp record(%Context{deps: d, actor: actor} = ctx, tx, area, cmd, attrs) do
    {document, viewer} =
      target(d, actor, cmd, tx) || same_content(d, actor, area.id, attrs, tx) ||
        {fresh(d, actor, area, cmd, attrs), Access.viewer(d, actor, area.id)}

    document = described(document, cmd)
    {with_version, version, existing?} = Document.add_version(document, attrs)
    shared = share(d, with_version, viewer, cmd)

    # whatever may refuse the record has been said; nothing is written yet
    VaultStore.if_kept(d, attrs.vault_ref, fn ->
      :ok = d.documents.save(tx, shared)
      if not existing?, do: tell(ctx, tx, area, shared, version)

      %{
        document_id: document.id,
        version: version.number,
        sha256: version.sha256,
        existing: existing?
      }
    end)
  end

  defp tell(%Context{deps: d} = ctx, tx, area, document, version) do
    event =
      Context.emit(ctx, tx, "DocumentDeposited", "document:#{document.id}", area.id, %{
        version: version.number,
        sha256: version.sha256
      })

    Notices.tell(ctx, tx, event, document, Notices.recipients(document, Context.now(d)))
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
  defp same_content(d, actor, area, attrs, tx) do
    viewer = Access.viewer(d, actor, area)

    d.documents.list(tx, %{area: area, sha256: attrs.sha256})
    |> Enum.find(&(Document.visible?(&1, viewer) and same_version?(Document.latest(&1), attrs)))
    |> case do
      nil -> nil
      document -> {document, viewer}
    end
  end

  defp same_version?(latest, attrs),
    do: latest.sha256 == attrs.sha256 and Document.link?(latest) == Document.link?(attrs)

  defp fresh(d, actor, area, cmd, attrs) do
    %Document{
      description: description!(cmd),
      id: Context.next_id(d, "document"),
      area: area.id,
      title: title(cmd) || attrs.name,
      tags: cmd[:tags] || [],
      depositor: actor.id,
      retain_until: cmd[:retain_until]
    }
  end

  # A blank description is none; a longer one than 2000 characters is refused before anything is stored.
  defp description!(cmd) do
    case String.trim(cmd[:description] || "") do
      "" ->
        nil

      text ->
        if String.length(text) > @description_max,
          do:
            Context.fail!(
              :invalid_input,
              "description is at most #{@description_max} characters"
            )

        text
    end
  end

  defp described(document, cmd) do
    case description!(cmd) do
      nil -> document
      text -> %{document | description: text}
    end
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

  defp content!(%{url: url} = cmd) when not is_nil(url) do
    if cmd[:text] || cmd[:file],
      do: Context.fail!(:invalid_input, "Send url, text or file, only one of them")

    case Address.check(url) do
      {:ok, address} ->
        %{content: address, name: address, media_type: "text/uri-list", link: true}

      {:error, reason} ->
        Context.fail!(:invalid_address, Address.message(reason))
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
end

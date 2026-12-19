defmodule Tejente.Knowledge.Documents.Application.ShareDocument do
  @moduledoc """
  CU4: names or removes recipients. `cmd`: `request_id`, `document_id`, `share_with`,
  `share_until`, `unshare`. For the depositor and the area owner.
  """
  alias Tejente.Knowledge.Documents.Application.{Access, Notices}
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> share(d, actor_id, cmd, Access.key(opts)) end)

  defp share(d, actor_id, cmd, key) do
    idempotency = Context.idempotency_key("custody_share", cmd.request_id)

    case d.idempotency.get(d.scope, idempotency) do
      nil -> change(d, actor_id, cmd, key, idempotency)
      previous -> previous
    end
  end

  defp change(d, actor_id, cmd, key, idempotency) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {document, _} = Access.visible!(d, actor, cmd.document_id)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, document.area, fn tx ->
      {current, viewer} = Access.visible!(d, actor, cmd.document_id, tx)
      :ok = Access.manage!(current, viewer)

      entries =
        Access.recipients(d, viewer, current.area, cmd[:share_with], cmd[:share_until])

      updated = current |> Document.unshare(cmd[:unshare] || []) |> Document.share(entries)
      :ok = d.documents.save(tx, updated)

      added = Enum.map(entries, & &1.to)

      event =
        Context.emit(ctx, tx, "DocumentShared", "document:#{updated.id}", updated.area, %{
          added: added,
          removed: cmd[:unshare] || []
        })

      Notices.tell(ctx, tx, event, updated, added)

      result = Access.present(updated, viewer, key)
      :ok = d.idempotency.save(tx, idempotency, result)
      result
    end)
  end
end

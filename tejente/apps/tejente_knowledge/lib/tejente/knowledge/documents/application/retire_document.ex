defmodule Tejente.Knowledge.Documents.Application.RetireDocument do
  @moduledoc """
  CU5: ends the custody of a document (`cmd`: `request_id`, `document_id`), for its depositor and
  the area owner. The record and its history stay; claims are not touched.
  """
  alias Tejente.Knowledge.Documents.Application.{Access, CustodyEnd}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> retire(d, actor_id, cmd) end)

  defp retire(d, actor_id, cmd) do
    idempotency = Context.idempotency_key("custody_retire", cmd.request_id)

    case d.idempotency.get(d.scope, idempotency) do
      nil -> retire_new(d, actor_id, cmd, idempotency)
      previous -> previous
    end
  end

  defp retire_new(d, actor_id, cmd, idempotency) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {document, _} = Access.visible!(d, actor, cmd.document_id)
    ctx = Context.new(d, actor)

    d.uow.in_areas(d.scope, [document.area, CustodyEnd.vault_lock()], fn tx ->
      {current, viewer} = Access.visible!(d, actor, cmd.document_id, tx)
      :ok = Access.manage!(current, viewer)
      CustodyEnd.retire(ctx, tx, current)

      result = %{document_id: current.id, status: :retired}
      :ok = d.idempotency.save(tx, idempotency, result)
      result
    end)
  end
end

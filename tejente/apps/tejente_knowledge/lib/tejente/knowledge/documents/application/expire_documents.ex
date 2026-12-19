defmodule Tejente.Knowledge.Documents.Application.ExpireDocuments do
  @moduledoc "expire_documents: background process that ends custodies past `retain_until` (CU7)."
  alias Tejente.Knowledge.Documents.Application.CustodyEnd
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}), do: Context.run(fn -> expire(d) end)

  defp expire(d) do
    now = Context.now(d)
    due = Enum.filter(d.documents.list(d.scope, %{}), &due?(&1, now))
    %{retired: Enum.flat_map(due, &retire(d, &1, now))}
  end

  defp due?(document, now),
    do:
      document.status == :active and document.retain_until != nil and
        DateTime.compare(document.retain_until, now) != :gt

  defp retire(d, candidate, now) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_areas(d.scope, [candidate.area, CustodyEnd.vault_lock()], fn tx ->
      current = d.documents.get(tx, candidate.id)

      if due?(current, now) do
        CustodyEnd.retire(ctx, tx, current)
        [current.id]
      else
        []
      end
    end)
  end
end

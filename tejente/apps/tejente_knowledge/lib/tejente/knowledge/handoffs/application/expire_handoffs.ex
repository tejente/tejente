defmodule Tejente.Knowledge.Handoffs.Application.ExpireHandoffs do
  @moduledoc "expire_handoffs: background process that deletes expired handoffs (HO6)."
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}) do
    Context.run(fn ->
      now = Context.now(d)
      {d, due} = Deps.deciding(d, & &1.handoffs.list(&1.scope, %{ended_by: now}))
      %{expired: Enum.map(due, &remove(d, &1))}
    end)
  end

  defp remove(d, handoff) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, handoff.area, fn tx ->
      :ok = d.handoffs.delete(tx, handoff.id)
      Context.emit(ctx, tx, "HandoffExpired", "handoff:#{handoff.id}", handoff.area, %{})
      handoff.id
    end)
  end
end

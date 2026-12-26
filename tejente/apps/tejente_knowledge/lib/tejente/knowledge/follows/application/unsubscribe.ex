defmodule Tejente.Knowledge.Follows.Application.Unsubscribe do
  @moduledoc """
  workflow unsubscribe (WF39, WF40): ends a subscription of the person and forgets what waited to be sent.
  `cmd`: `request_id`, `id`. Returns `{:ok, %{subscription_id, removed}}`.
  """
  alias Tejente.Knowledge.Follows.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    key = Context.idempotency_key("workflow_unsubscribe", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> remove(d, actor, cmd, key)
      previous -> previous
    end
  end

  defp remove(d, actor, cmd, key) do
    seen = Support.mine!(d, actor, cmd[:id], d.scope)

    d.uow.in_area(d.scope, seen.area, fn tx ->
      :ok = d.follows.remove(tx, seen.id)
      result = %{subscription_id: seen.id, removed: true}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end

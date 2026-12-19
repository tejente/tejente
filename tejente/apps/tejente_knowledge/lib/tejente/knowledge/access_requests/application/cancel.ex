defmodule Tejente.Knowledge.AccessRequests.Application.Cancel do
  @moduledoc "AR2: who asked takes a pending request back. `cmd`: `request_id`, `id`."
  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.AccessRequests.Domain.AccessRequest
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    key = Context.idempotency_key("access_cancel", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> cancel(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp cancel(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    request = Support.mine!(d, actor, cmd[:id], d.scope)

    d.uow.in_area(d.scope, request.area, fn tx ->
      current = d.access_requests.get_request(tx, request.id)
      cancelled = Context.ok!(AccessRequest.cancel(current, actor.id, Context.now(d)))
      :ok = d.access_requests.save_request(tx, cancelled)
      # no domain event tells it: the trays of who decides learn it from their queue (PN20)
      if d.trays, do: :ok = d.trays.note(tx, "AccessCancelled")

      result = %{id: cancelled.id, state: cancelled.state}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end

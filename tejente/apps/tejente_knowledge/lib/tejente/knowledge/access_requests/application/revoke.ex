defmodule Tejente.Knowledge.AccessRequests.Application.Revoke do
  @moduledoc """
  AR7: who decides in the area takes a current grant back, with a reason. `cmd`: `request_id`, `id` (the
  request, `areq_…`) and `reason`. Who was given it is told by handoff.
  """
  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    key = Context.idempotency_key("access_revoke", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> revoke(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp revoke(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    request = Support.mine!(d, actor, cmd[:id], d.scope)

    if not Support.decides?(d, actor, request.area, "reject"),
      do:
        Context.fail!(
          :forbidden,
          "Only who decides in area #{request.area} can revoke an access"
        )

    reason = reason!(cmd[:reason])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, request.area, fn tx ->
      current = d.access_requests.get_request(tx, request.id)

      grant =
        Support.grant_of(d, current, tx) ||
          Context.fail!(:invalid_transition, "Access request #{current.id} has no grant")

      now = Context.now(d)
      revoked = Context.ok!(AccessGrant.revoke(grant, actor.id, now, reason))
      :ok = d.access_requests.save_grant(tx, revoked)
      updated = AccessRequest.revoked(current, actor.id, now, reason)
      :ok = d.access_requests.save_request(tx, updated)
      Support.emit(ctx, tx, "AccessRevoked", updated, %{grant: revoked.id})

      Support.tell(
        ctx,
        tx,
        updated,
        "Your access to #{updated.area} (#{updated.id}) was revoked: #{reason}"
      )

      result = %{id: updated.id, grant: revoked.id, state: :revoked}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp reason!(reason) do
    reason = String.trim(reason || "")

    cond do
      reason == "" ->
        Context.fail!(:reason_required, ~s("revoke" requires a reason))

      String.length(reason) > 1000 ->
        Context.fail!(:invalid_input, "reason has at most 1000 characters")

      true ->
        reason
    end
  end
end

defmodule Tejente.Knowledge.Pointers.Application.Verify do
  @moduledoc """
  pointer verify (PT29, ADR-063): someone who writes in the area of a pointer says whether it still resolves.

  `cmd`: `request_id`, `id`, `outcome` (`:ok` or `:broken`) and `reason` (required when broken, at most 1000;
  through the forbidden data of the area of the pointer and of its destination). `:ok` records who and when,
  stops it being broken or stale and closes the gap its problem had opened. `:broken` records why, who and when
  and tells the owner of the area; a notice that fails never undoes the mark (the health process retries it).
  Writing is the permission `knowledge.pointer.write`, checked at the edge; here the actor has to see the
  pointer (area and destination) and the area has to take writes.

  Returns `{:ok, %{pointer_id, outcome, health}}` plus `closed_gap` when a gap was closed; repeating the
  `request_id` answers the same.
  """
  alias Tejente.Knowledge.Pointers.Application.{Notices, Support}
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> verify(d, actor_id, cmd) end)

  defp verify(d, actor_id, cmd) do
    key = Context.idempotency_key("pointer_verify", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> verify_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp verify_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    outcome = outcome!(cmd[:outcome])
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = reason!(d, actor, seen, area, outcome, cmd[:reason])
    ctx = Context.new(d, actor)

    result =
      d.uow.in_area(d.scope, area.id, fn tx ->
        pointer = Support.visible!(d, actor, seen.id, tx)
        {checked, closed} = apply_outcome(d, ctx, tx, pointer, outcome, cmd[:reason])
        :ok = d.pointers.save(tx, checked)

        result =
          Context.compact(%{
            pointer_id: checked.id,
            outcome: outcome,
            health: checked.health,
            closed_gap: closed
          })

        :ok = d.idempotency.save(tx, key, result)
        result
      end)

    if outcome == :broken, do: Notices.tell_owner(d, result.pointer_id)
    result
  end

  defp apply_outcome(d, ctx, tx, pointer, :ok, _reason) do
    checked = Context.ok!(Pointer.verify(pointer, ctx.actor.id, Context.now(d)))
    closed = Notices.close_gap(d, ctx, tx, pointer)
    Context.emit(ctx, tx, "PointerVerified", "pointer:#{pointer.id}", pointer.area, %{})
    {checked, closed}
  end

  defp apply_outcome(d, ctx, tx, pointer, :broken, reason) do
    checked = Context.ok!(Pointer.mark_broken(pointer, ctx.actor.id, Context.now(d), reason))
    Context.emit(ctx, tx, "PointerBroken", "pointer:#{pointer.id}", pointer.area, %{})
    {checked, nil}
  end

  defp outcome!(outcome) when outcome in [:ok, :broken], do: outcome
  defp outcome!(_), do: Context.fail!(:invalid_input, "outcome is ok or broken")

  # The reason travels with the answers and the notice: it keeps no more than the areas allow.
  defp reason!(_d, _actor, _pointer, _area, :ok, _reason), do: :ok

  defp reason!(d, actor, pointer, area, :broken, reason) do
    destination = Support.destination!(d, actor, pointer.destination, d.scope)
    :ok = Support.forbidden!(d, area, [reason])
    Support.forbidden!(d, Context.must_area(d, destination.area), [reason])
  end
end

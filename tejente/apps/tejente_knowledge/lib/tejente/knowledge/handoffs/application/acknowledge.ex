defmodule Tejente.Knowledge.Handoffs.Application.Acknowledge do
  @moduledoc """
  HO5: records who took it. `cmd`: `request_id`, `handoff_id`, `done`. Taking a handoff anchored to a work moves
  it from `open` to `in_progress` when the one who takes it is an assignee (WK8).
  """
  alias Tejente.Knowledge.Handoffs.Application.Support
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd, opts) end)

  defp once(d, actor_id, cmd, opts) do
    idempotency = Context.idempotency_key("handoff_ack", cmd.request_id)

    case d.idempotency.get(d.scope, idempotency) do
      nil -> acknowledge(d, actor_id, cmd, opts, idempotency)
      previous -> previous
    end
  end

  defp acknowledge(d, actor_id, cmd, opts, idempotency) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = Support.mine!(d, actor, cmd.handoff_id, d.scope).area
    ctx = Context.new(d, actor)
    key = Support.key(opts)

    d.uow.in_area(d.scope, area, fn tx ->
      handoff = Support.mine!(d, actor, cmd.handoff_id, tx)
      :ok = Support.current!(handoff)
      ack = %{by: actor.id, key: key.name, key_id: key.id, at: Context.now(d)}
      updated = Handoff.acknowledge(handoff, ack, cmd[:done] == true)
      :ok = d.handoffs.save(tx, updated)
      :ok = progress_work(d, ctx, tx, actor, handoff)

      Context.emit(ctx, tx, "HandoffAcknowledged", "handoff:#{handoff.id}", area, %{
        done: cmd[:done] == true
      })

      result = %{handoff_id: handoff.id, status: updated.status}
      :ok = d.idempotency.save(tx, idempotency, result)
      result
    end)
  end

  # Taking a handoff anchored to a work moves it from `open` to `in_progress` when the one who takes it
  # is an assignee (WK8, request 17). Nothing else changes: not another state, not another person.
  defp progress_work(d, ctx, tx, actor, %{anchor: %{type: :work, id: id}} = handoff) do
    with %Work{state: :open} = work <- d.work.get(tx, id),
         true <- Work.assignee?(work, actor.id),
         {:ok, moved} <-
           Work.move(
             work,
             :in_progress,
             actor.id,
             Context.now(d),
             "Acuse de recibo del handoff #{handoff.id}"
           ) do
      :ok = d.work.save(tx, moved)

      Context.emit(ctx, tx, "WorkStateChanged", "work:#{id}", moved.area, %{
        to: :in_progress,
        reason: "handoff acknowledged"
      })
    end

    :ok
  end

  defp progress_work(_d, _ctx, _tx, _actor, _handoff), do: :ok
end

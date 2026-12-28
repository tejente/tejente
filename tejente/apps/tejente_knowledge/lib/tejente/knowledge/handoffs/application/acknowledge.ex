defmodule Tejente.Knowledge.Handoffs.Application.Acknowledge do
  @moduledoc """
  HO5: records who took it. `cmd`: `request_id`, `handoff_id`, `done`. Taking a handoff anchored to a work moves
  it from `open` to `in_progress` when the one who takes it is an assignee (WK8), and the key that takes it claims
  the work when the handoff is that of its assignment (WK19). A work another key holds, or given to another agent, is left as it is (WK21). `opts`: `key`,
  `key_id` and `available`.
  """
  alias Tejente.Knowledge.Handoffs.Application.Support
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.{Dependencies, Work}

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
      started = progress_work(d, ctx, tx, actor, handoff, key, Map.get(opts, :available, []))

      Context.emit(ctx, tx, "HandoffAcknowledged", "handoff:#{handoff.id}", area, %{
        done: cmd[:done] == true
      })

      result = Map.merge(%{handoff_id: handoff.id, status: updated.status}, not_started(started))
      :ok = d.idempotency.save(tx, idempotency, result)
      result
    end)
  end

  # about a work that waits, the answer says that nothing was started, and no more (WK34)
  defp not_started(:ok), do: %{}

  defp not_started(:waiting),
    do: %{
      waiting: true,
      hint: "Acknowledged, but the work is not started: it waits for other works (see work get)."
    }

  # Taking a handoff anchored to a work moves it from `open` to `in_progress` when the one who takes it is
  # an assignee (WK8, request 17). With the handoff of the assignment, the key also claims it (WK19), also
  # when it is already in progress. Nothing else changes: not another state, not another person.
  defp progress_work(d, ctx, tx, actor, %{anchor: %{type: :work, id: id}} = handoff, key, offered) do
    case d.work.get(tx, id) do
      nil ->
        :ok

      work ->
        # about a work that waits, taking it only says "I know" (WK34)
        if waiting?(d, tx, work),
          do: waiting_seen(d, actor, work),
          else:
            take(d, ctx, tx, work, %{actor: actor, handoff: handoff, key: key, offered: offered})
    end
  end

  defp progress_work(_d, _ctx, _tx, _actor, _handoff, _key, _offered), do: :ok

  defp waiting_seen(d, actor, work),
    do: if(Context.can_see_area?(d, actor, work.area), do: :waiting, else: :ok)

  defp take(d, ctx, tx, work, %{actor: actor, handoff: handoff, key: key, offered: offered}) do
    now = Context.now(d)

    with {:ok, mine} <- as_assignee(work, actor, handoff, key, now, offered),
         true <- Work.may_take?(mine, actor.id, key, now, offered),
         {:ok, moved} <- progressed(mine, actor, handoff, now) do
      claimed = claimed(moved, actor, handoff, key, now, offered, moved.state != work.state)

      if claimed != work do
        :ok = d.work.save(tx, claimed)
        :ok = claim_changed(d, tx, work, claimed)
      end

      if moved.state != work.state,
        do:
          Context.emit(ctx, tx, "WorkStateChanged", "work:#{work.id}", moved.area, %{
            to: :in_progress,
            reason: "handoff acknowledged"
          })
    end

    :ok
  end

  defp waiting?(d, tx, work) do
    rows = d.dependencies.of_works(tx, [work.id])
    # read without locks: they belong to other areas
    targets = d.work.get_many(d.scope, Enum.map(rows, & &1.depends_on))
    Dependencies.waiting?(work, rows, Map.new(targets, &{&1.id, &1}))
  end

  # An assignee, or a holder taking the role work whose handoff to the role this is (WF15).
  defp as_assignee(work, actor, handoff, key, now, offered) do
    cond do
      Work.assignee?(work, actor.id) ->
        {:ok, work}

      Work.role_assignment?(handoff, work) and
          Work.role_takeable?(work, actor.id, actor.roles, key, now, offered) ->
        {:ok, Work.take_role(work, actor.id, now)}

      true ->
        :unrelated
    end
  end

  defp progressed(%Work{state: :open} = work, actor, handoff, now),
    do:
      Work.move(
        work,
        :in_progress,
        actor.id,
        now,
        "Acuse de recibo del handoff #{handoff.id}"
      )

  defp progressed(%Work{state: :in_progress} = work, _actor, _handoff, _now), do: {:ok, work}

  defp progressed(_work, _actor, _handoff, _now), do: :unrelated

  defp claimed(work, actor, handoff, key, now, offered, moved?) do
    assignment = Enum.find(work.assignees, &(&1.id == actor.id))

    if Work.assignment?(handoff, work.id, actor.id, assignment) or
         Work.role_assignment?(handoff, work),
       do: Work.claim(work, actor.id, key, now, offered, moved?),
       else: work
  end

  # A claim changes what keys may take: told to the prepared trays (PN20).
  defp claim_changed(%{trays: trays}, tx, %{claim: before}, %{claim: claim})
       when not is_nil(trays) and before != claim,
       do: trays.note(tx, "WorkClaimed")

  defp claim_changed(_d, _tx, _before, _after), do: :ok
end

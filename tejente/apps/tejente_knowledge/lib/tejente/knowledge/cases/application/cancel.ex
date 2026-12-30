defmodule Tejente.Knowledge.Cases.Application.Cancel do
  @moduledoc """
  workflow case-cancel (WF20): ends a case and closes as `obsolete` its open works, with the reason. `cmd`:
  `request_id`, `id` and `reason`. Who started it and the owner of the area may. It is a decision about the
  case, so a lease on one of its works does not hold it back. Returns `{:ok, %{case_id, state, closed}}`.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Unblock
  alias Tejente.Knowledge.Work.Domain.Work

  @max_reason 1000

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    key = Context.idempotency_key("case_cancel", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> cancel(d, actor_id, cmd, key)
      previous -> previous
    end
    |> tap(&Unblock.closed(d, &1.closed))
  end

  defp cancel(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)

    if seen.author != actor.id and not Support.owner?(d, actor, area.id),
      do: Context.fail!(:forbidden, "Only who started a case and the owner of its area cancel it")

    reason = reason!(d, area, cmd[:reason])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      c = Support.visible!(d, actor, seen.id, tx)
      {c, closed} = down(d, ctx, tx, c, reason)
      result = %{case_id: c.id, state: c.state, closed: closed}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  @doc false
  # Ends the case and closes its open works as obsolete, by the actor of `ctx`, inside its unit of work.
  def down(d, ctx, tx, %Case{} = c, reason) do
    by = ctx.actor.id
    now = Context.now(d)
    c = Context.ok!(Case.cancel(c, by, reason, now))

    closed =
      for work <- d.work.get_many(tx, Enum.map(c.steps, & &1.work_id)), Work.open?(work) do
        done = Context.ok!(Work.close(work, :obsolete, reason, by, now))
        :ok = d.work.save(tx, done)

        Context.emit(ctx, tx, "WorkClosed", "work:#{work.id}", work.area, %{
          outcome: :obsolete,
          reason: reason,
          claim_id: nil
        })

        work.id
      end

    :ok = d.cases.save(tx, c)
    Support.emit(ctx, tx, "CaseCancelled", c, %{phase: c.phase})
    {c, closed}
  end

  defp reason!(d, area, value) do
    reason = String.trim(to_string(value || ""))

    cond do
      reason == "" ->
        Context.fail!(:reason_required, "Cancelling a case needs a reason")

      String.length(reason) > @max_reason ->
        Context.fail!(:invalid_input, "reason has at most #{@max_reason} characters")

      d.forbidden.detect(reason, area.policy.forbidden_data) != [] ->
        Context.fail!(:forbidden_data, "The reason carries what area #{area.id} does not keep")

      true ->
        reason
    end
  end
end

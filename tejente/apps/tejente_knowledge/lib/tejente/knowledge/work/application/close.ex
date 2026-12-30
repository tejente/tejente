defmodule Tejente.Knowledge.Work.Application.Close do
  @moduledoc """
  work close (request 17, WK3): ends a work as `done`, `rejected` or `obsolete`, always with a reason.
  `cmd`: `request_id`, `id`, `outcome`, `reason` and, for `done`, either `claim_id` (an existing claim the actor
  sees) or `claim` (`text`, `source`, `claim_type`, `tags`): a claim **proposed** in the work's area through
  `propose`, so the write policy of the area decides whether it is published or waits for its owner. Either
  becomes the result linked to the work: the work expires as a task, its result stays as knowledge. If the
  work links exactly one open gap, the proposed claim resolves it (WK9). A claim that cannot be proposed
  refuses the closing and the work stays as it was.

  The author, an assignee and the owner of the area close it. A closed work is final. An agent key other than the
  one that holds it is refused (WK20); closing releases the claim.
  The work of a phase of a case (ADR-081) also takes `branch` (`yes` or `no`) where the phase asks a question,
  and `opts[:decide]`, set by the edge when the key holds `knowledge.claim.decide`, where it needs approval.
  Closing it advances the case in the same transaction; `case` in the result says where it stands and `handoffs`
  whether the next one was told.

  Returns `{:ok, %{work_id, state, claim_id, claim_status}}` (`published` or `queued` for a proposed claim).
  """
  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.{Notify, Support, Unblock}
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> close(d, actor_id, cmd, opts) end)

  defp close(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("work_close", cmd.request_id)

    result =
      case d.idempotency.get(d.scope, key) do
        nil -> close_new(d, actor_id, cmd, key, opts)
        previous -> previous
      end

    answer = told(d, actor_id, result, cmd.request_id, opts)
    Unblock.closed(d, [result.work_id])
    answer
  end

  # The handoffs of an advance go after it is saved; a repeated request sends none twice.
  defp told(_d, _actor_id, result, _request_id, _opts) when not is_map_key(result, :case),
    do: result

  defp told(d, actor_id, %{case: advance} = result, request_id, opts) do
    handoffs =
      case advance do
        %{next_work_id: id, notify: to} when is_binary(id) ->
          Notify.run(d, actor_id, d.work.get(d.scope, id), [to], request_id, opts)

        _ ->
          []
      end

    _ = d.closing.after_close(d, actor_id, result, request_id, opts)

    result
    |> Map.put(:case, Map.delete(advance, :notify))
    |> Map.put(:handoffs, handoffs)
  end

  defp close_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = Support.require_manager!(d, actor, seen)
    caller = Support.key(opts)
    available = Support.available(opts)
    # before a claim is proposed for a work that may not be closed
    :ok = Support.free!(seen, actor.id, caller, Context.now(d), available)
    outcome = outcome!(cmd[:outcome])
    reason = Support.reason!(cmd[:reason], true)
    :ok = Support.forbidden!(d, area, [reason])
    :ok = d.closing.check!(d, seen, outcome, cmd, opts)
    {claim_id, claim_status} = claim!(d, actor, seen, outcome, cmd, opts)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      work = Support.visible!(d, actor, seen.id, tx)
      now = Context.now(d)
      :ok = Support.free!(work, actor.id, caller, now, available)
      # asked again under the lock: its case may have changed version since (WF55)
      :ok = d.closing.check!(d, work, outcome, cmd, opts)
      extra = if claim_id, do: %{claim_id: claim_id, claim_status: claim_status}, else: %{}
      {work, recorded} = d.closing.record(d, work, outcome, actor.id, now)
      extra = Map.merge(extra, recorded)
      closed = Context.ok!(Work.close(work, outcome, reason, actor.id, now, extra))

      closed =
        if claim_id,
          do: elem(Work.relink(closed, [%{type: :claim, id: claim_id}], [], actor.id, now), 0),
          else: closed

      :ok = d.work.save(tx, closed)

      event =
        Context.emit(ctx, tx, "WorkClosed", "work:#{work.id}", area.id, %{
          outcome: outcome,
          reason: reason,
          claim_id: claim_id
        })

      # the one who asked hears it was closed, unless they closed it themselves
      if Work.member?(closed.author) and closed.author != actor.id,
        do:
          Context.notify(
            ctx,
            tx,
            closed.author,
            event,
            "Trabajo cerrado (#{outcome}): #{closed.title} (#{closed.id})"
          )

      result =
        Context.compact(%{
          work_id: work.id,
          state: outcome,
          claim_id: claim_id,
          claim_status: claim_status,
          case: d.closing.advance(d, ctx, tx, closed, Map.put(cmd, :outcome, outcome))
        })

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp outcome!(value) do
    outcome =
      if is_binary(value),
        do: Enum.find(Work.closed(), &(Atom.to_string(&1) == value)),
        else: value

    if outcome in Work.closed(),
      do: outcome,
      else: Context.fail!(:invalid_input, "outcome is done, rejected or obsolete")
  end

  defp claim!(d, actor, work, outcome, cmd, opts) do
    cond do
      is_nil(cmd[:claim_id]) and is_nil(cmd[:claim]) ->
        {nil, nil}

      outcome != :done ->
        Context.fail!(:invalid_input, "Only a work closed as done leaves a claim")

      cmd[:claim_id] && cmd[:claim] ->
        Context.fail!(:invalid_input, "Give claimId or claim, not both")

      cmd[:claim_id] ->
        {existing!(d, actor, cmd.claim_id), nil}

      true ->
        propose!(d, actor, work, cmd, opts)
    end
  end

  defp existing!(d, actor, id) do
    claim = d.claims.get(d.scope, id)

    if !claim or !Context.can_see?(d, actor, claim),
      do: Context.fail!(:link_not_found, "claim #{id} not found"),
      else: claim.id
  end

  # The claim the work leaves: proposed in its area, so the area's policy applies; and resolving the gap
  # the work is about, when it is exactly one and still waiting (WK9).
  defp propose!(d, actor, work, cmd, opts) do
    claim = cmd.claim

    proposal =
      Context.compact(%{
        request_id: "#{cmd.request_id}:claim",
        type: :new,
        area: work.area,
        text: claim[:text],
        source: claim[:source],
        claim_type: claim[:claim_type],
        tags: claim[:tags],
        resolves_gap: open_gap(d, work)
      })

    case Propose.run(d, actor.id, proposal, opts) do
      {:ok, %{status: status, claim_id: id}} when status in [:published, :queued] ->
        {id, status}

      {:ok, %{status: :rejected, violations: [first | _]}} ->
        Context.fail!(first.code, "The claim cannot be proposed: #{first.message}")

      {:ok, other} ->
        Context.fail!(:invalid_input, "The claim cannot be proposed (#{inspect(other[:status])})")

      {:error, error} ->
        raise error
    end
  end

  defp open_gap(d, work) do
    case for %{type: :gap, id: id} <- work.links, do: id do
      [id] ->
        gap = d.gaps.get(d.scope, id)
        if gap && gap.state in [:open, :predicted], do: id

      _ ->
        nil
    end
  end
end

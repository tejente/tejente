defmodule Tejente.Knowledge.Work.Application.Update do
  @moduledoc """
  work update (request 17, WK2, WK3, WK6): change a work and leave the trace of who, when and why.

  `cmd`: `request_id`, `id` and any of `title`, `description`, `acceptance`, `priority`, `due_at` (or
  `clear_due: true`), `lease_minutes`, `assign` and `unassign` (members), `agent` (`%{id, name}`, with exactly one
  in `assign`: a new one gets it, one already there changes to it), `add_links` and `remove_links`, `state` (`open`,
  `in_progress` or `blocked`; closing is `close`) and `reason`.

  The author, an assignee and the owner of the area change a work and its state; only the author and the
  owner assign or unassign. Blocking needs a reason. Returns `{:ok, %{work_id, changed, added, removed}}`:
  `added` is who was assigned now, `reassigned` (when any) whose agent changed, and `handoffs` whether each got
  their handoff (`Notify`).

  The calling key comes in `opts` (`key`, `key_id`, `available`): an agent key that asks for `state` while another
  holds the work is refused, also when the same call releases that claim; asking for `in_progress` takes it; any
  update of the holder renews the lease while it lasts (WK19, WK20). `offered` (the agents the assignees offer)
  lets a revoked agent stop restricting who is not assigned.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.{Create, Notify, Support}
  alias Tejente.Knowledge.Work.Domain.Work

  @states [:open, :in_progress, :blocked]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> update(d, actor_id, cmd, opts) end)

  defp update(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("work_update", cmd.request_id)

    result =
      case d.idempotency.get(d.scope, key) do
        nil -> update_new(d, actor_id, cmd, key, opts)
        previous -> previous
      end

    # Who is new on the work gets the handoff, after it is saved; a repeated request sends none twice.
    work = d.work.get(d.scope, result.work_id)
    to_tell = result.added ++ Map.get(result, :reassigned, [])
    Map.put(result, :handoffs, Notify.run(d, actor_id, work, to_tell, cmd.request_id, opts))
  end

  defp update_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = Support.require_manager!(d, actor, seen)

    :ok = may_assign!(d, actor, seen, cmd)
    changes = changes!(d, actor, area, cmd)
    assign = Support.assignees!(d, cmd[:assign])
    agent = Support.agent!(cmd[:agent], assign)
    caller = Support.key(opts)
    available = Support.available(opts)
    add = Support.links!(d, actor, cmd[:add_links])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      work = Support.visible!(d, actor, seen.id, tx)
      now = Context.now(d)
      reason = Support.reason!(cmd[:reason], false)

      before = work
      {work, changed} = Work.edit(work, changes, actor.id, now)
      {work, removed} = Work.unassign(work, List.wrap(cmd[:unassign]), actor.id, now)
      {work, added} = Work.assign(work, assign, actor.id, now, agent)
      {work, reassigned} = reassign(work, assign -- added, agent, actor.id, now)
      {work, relinked?} = Work.relink(work, add, List.wrap(cmd[:remove_links]), actor.id, now)

      # against the claim as it was: a key that does not hold it cannot release and take it in one call
      if cmd[:state], do: :ok = Support.free!(before, actor.id, caller, now, available)
      {work, moved?} = move(work, cmd[:state], actor.id, now, reason)
      held = work.claim
      take? = to_string(cmd[:state]) == "in_progress"
      ask = %{take?: take?, moved?: moved?, keys: available, offered: Support.offered(opts)}
      work = hold(work, actor.id, caller, now, ask)

      :ok = d.work.save(tx, work)
      :ok = tell_claim(d, tx, seen.claim, work.claim)
      events(ctx, tx, work, %{added: added, removed: removed, moved?: moved?, reason: reason})

      result = %{
        work_id: work.id,
        changed:
          changed ++
            if(relinked?, do: [:links], else: []) ++
            if(moved?, do: [:state], else: []) ++
            if(reassigned != [], do: [:agent], else: []) ++
            if(not moved? and new_claim?(held, work.claim, now), do: [:claim], else: []),
        added: added,
        removed: removed
      }

      result = with_reassigned(result, reassigned)

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp may_assign!(d, actor, work, cmd) do
    assigning = List.wrap(cmd[:assign]) ++ List.wrap(cmd[:unassign]) != []

    if assigning and not Support.assigner?(d, actor, work),
      do: Context.fail!(:forbidden, "Only the author and the owner of the area assign work"),
      else: :ok
  end

  defp tell_claim(_d, _tx, claim, claim), do: :ok
  defp tell_claim(d, tx, _before, _after), do: Support.claim_changed(d, tx)

  defp with_reassigned(result, []), do: result
  defp with_reassigned(result, reassigned), do: Map.put(result, :reassigned, reassigned)

  # Asking for `in_progress` takes the work; any other update of the holder renews its lease.
  defp hold(work, actor_id, caller, now, %{take?: true} = ask) do
    :ok = Support.not_reserved!(work, actor_id, caller, ask.keys, ask.offered)
    Work.claim(work, actor_id, caller, now, ask.keys, ask.moved?)
  end

  defp hold(work, _actor_id, caller, now, _ask), do: Work.renew(work, caller, now)

  defp reassign(work, _ids, nil, _by, _at), do: {work, []}
  defp reassign(work, [], _agent, _by, _at), do: {work, []}

  defp reassign(work, [id], agent, by, at) do
    case Work.set_agent(work, id, agent, by, at) do
      {work, true} -> {work, [id]}
      {work, false} -> {work, []}
    end
  end

  # Another holder, or the same one taking it again after its lease.
  defp new_claim?(_before, nil, _now), do: false
  defp new_claim?(nil, _claim, _now), do: true

  defp new_claim?(before, claim, now),
    do: before.key_id != claim.key_id or (Work.lapsed?(before, now) and before != claim)

  defp changes!(d, actor, area, cmd) do
    changes =
      %{}
      |> put_if(cmd, :title, fn v -> Support.title!(v) end)
      |> put_if(cmd, :description, &Support.description!/1)
      |> put_if(cmd, :acceptance, &Support.acceptance!/1)
      |> put_if(cmd, :priority, &Support.priority!/1)
      |> put_if(cmd, :due_at, &Create.due!/1)
      |> put_if(cmd, :lease_minutes, &Support.lease!/1)

    changes = if cmd[:clear_due], do: Map.put(changes, :due_at, nil), else: changes

    :ok =
      Support.forbidden!(
        d,
        area,
        [changes[:title], changes[:description], changes[:acceptance]]
      )

    _ = actor
    changes
  end

  defp put_if(map, cmd, field, fun),
    do:
      if(Map.has_key?(cmd, field) and not is_nil(cmd[field]),
        do: Map.put(map, field, fun.(cmd[field])),
        else: map
      )

  defp move(work, nil, _by, _at, _reason), do: {work, false}
  defp move(%Work{state: state} = work, to, _by, _at, _reason) when to == state, do: {work, false}

  defp move(work, to, by, at, reason) do
    to = if is_binary(to), do: Enum.find(@states, &(Atom.to_string(&1) == to)), else: to

    if to not in @states,
      do:
        Context.fail!(:invalid_input, "state is open, in_progress or blocked: closing is `close`")

    {Context.ok!(Work.move(work, to, by, at, reason)), true}
  end

  defp events(ctx, tx, work, %{added: added, removed: removed, moved?: moved?, reason: reason}) do
    if added != [],
      do: Context.emit(ctx, tx, "WorkAssigned", "work:#{work.id}", work.area, %{to: added})

    if removed != [],
      do: Context.emit(ctx, tx, "WorkUnassigned", "work:#{work.id}", work.area, %{from: removed})

    if moved?,
      do:
        Context.emit(ctx, tx, "WorkStateChanged", "work:#{work.id}", work.area, %{
          to: work.state,
          reason: reason
        })

    :ok
  end
end

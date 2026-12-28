defmodule Tejente.Knowledge.Work.Application.Update do
  @moduledoc """
  work update (request 17, WK2, WK3, WK6): change a work and leave the trace of who, when and why.

  `cmd`: `request_id`, `id` and any of `title`, `description`, `acceptance`, `priority`, `due_at` (or
  `clear_due: true`), `lease_minutes`, `assign` and `unassign` (members), `agent` (`%{id, name}`, with exactly one
  in `assign`: a new one gets it, one already there changes to it), `add_links` and `remove_links`,
  `add_depends_on` and `remove_depends_on` (ids of works it waits for, while it is not closed; `Declare`), `state` (`open`,
  `in_progress` or `blocked`; closing is `close`) and `reason`.

  The author, an assignee and the owner of the area change a work and its state; only the author and the
  owner assign or unassign. Blocking needs a reason. Returns `{:ok, %{work_id, changed, added, removed}}`:
  `added` is who was assigned now, `reassigned` (when any) whose agent changed, and `handoffs` whether each got
  their handoff (`Notify`). A `reason` with a call that changes nothing (no move, no field, assignee or link that
  differs, no new holder) is refused and writes nothing (WK28): it would be lost, and belongs in `work note`.

  The calling key comes in `opts` (`key`, `key_id`, `available`): an agent key that asks for `state` while another
  holds the work is refused, also when the same call releases that claim; asking for `in_progress` takes it; any
  update of the holder renews the lease while it lasts (WK19, WK20). `offered` (the agents the assignees offer)
  lets a revoked agent stop restricting who is not assigned.

  A key that asks for `in_progress` on a work that would still wait for another is refused (`work_waiting`),
  unless it says `start_anyway`, which the history keeps (WK33). The person on the web is not refused, unless
  the screen asks to be (WK43): with `confirm_waiting` in `opts` (what the person was shown, or nil) a start
  of a work that waits is refused (`work_waiting`, with `waits_for` in its details) while that is not what it
  waits for now, asked under the lock of its area.

  A holder of the role of a role work (ADR-081) who asks for `in_progress` takes it and becomes its assignee
  (WF15), while nobody has it or the lease of whoever took it lapsed.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  alias Tejente.Knowledge.Work.Application.{
    Create,
    Declare,
    Notify,
    Support,
    Unblock,
    Waiting
  }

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
    handoffs = Notify.run(d, actor_id, work, to_tell, cmd.request_id, opts)

    answer = routed(d, actor_id, Map.put(result, :handoffs, handoffs), cmd.request_id, opts)
    :ok = unblock(d, result)
    answer
  end

  # the route of a blocked phase closes its work; new dependencies may have ended meanwhile
  defp unblock(d, %{case: _, work_id: id}), do: Unblock.closed(d, [id])

  defp unblock(d, %{changed: changed, work_id: id}),
    do: if(:depends_on in changed, do: Unblock.works(d, [id]), else: :ok)

  # The handoffs of the route of a blocked phase (ADR-082), after it is saved.
  defp routed(d, actor_id, %{case: advance} = result, request_id, opts) do
    # its own id: the same call may have told the same person about an assignment
    next =
      case advance do
        %{next_work_id: id, notify: to} when is_binary(id) ->
          Notify.run(d, actor_id, d.work.get(d.scope, id), [to], "#{request_id}:next", opts)

        _ ->
          []
      end

    told = d.closing.after_close(d, actor_id, result, request_id, opts)

    result
    |> Map.put(:case, Map.drop(advance, [:notify, :escalate]))
    |> Map.update!(:handoffs, &(&1 ++ next ++ told))
  end

  defp routed(_d, _actor_id, result, _request_id, _opts), do: result

  defp update_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = may_change!(d, actor, seen, cmd, Support.key(opts), Support.available(opts))

    :ok = may_assign!(d, actor, seen, cmd)
    changes = changes!(d, actor, area, cmd)
    assign = Support.assignees!(d, cmd[:assign])
    agent = Support.agent!(cmd[:agent], assign)
    caller = Support.key(opts)
    available = Support.available(opts)
    add = Support.links!(d, actor, cmd[:add_links])
    {wait_for, drop, why, locks} = dependencies(d, area, cmd)
    ctx = Context.new(d, actor)

    apply_change = fn tx ->
      work = Support.visible!(d, actor, seen.id, tx)
      now = Context.now(d)
      reason = Support.reason!(cmd[:reason], false)

      :ok = may_change!(d, actor, work, cmd, caller, available)
      before = work
      depends = depend(d, actor, tx, before, {wait_for, drop, %{at: now, reason: why}})
      {work, changed} = Work.edit(work, changes, actor.id, now)
      {work, removed} = Work.unassign(work, List.wrap(cmd[:unassign]), actor.id, now)
      {work, added} = Work.assign(work, assign, actor.id, now, agent)
      {work, reassigned} = reassign(work, assign -- added, agent, actor.id, now)
      {work, relinked?} = Work.relink(work, add, List.wrap(cmd[:remove_links]), actor.id, now)

      # against the claim as it was: a key that does not hold it cannot release and take it in one call
      if cmd[:state], do: :ok = Support.free!(before, actor.id, caller, now, available)
      {work, taken?} = take_role(work, actor, cmd[:state], caller, now, available)
      {work, moved?} = move(work, cmd[:state], actor.id, now, reason)
      held = work.claim
      take? = to_string(cmd[:state]) == "in_progress"
      ask = %{take?: take?, moved?: moved?, keys: available, offered: Support.offered(opts)}
      work = hold(work, actor.id, caller, now, ask)
      work = waits!(d, actor, tx, work, {before.state, moved?}, {cmd, caller, opts})

      :ok =
        reason_kept!(reason, %{
          flags: [moved?, relinked?, taken?, depends != [], new_claim?(held, work.claim, now)],
          lists: [changed, added, removed, reassigned]
        })

      blocking? = moved? and work.state == :blocked
      :ok = check_block!(d, work, blocking?, opts)

      :ok = d.work.save(tx, work)
      :ok = tell_claim(d, tx, seen.claim, work.claim)
      events(ctx, tx, work, %{added: added, removed: removed, moved?: moved?, reason: reason})
      :ok = depends_event(ctx, tx, work, depends)

      result = %{
        work_id: work.id,
        changed:
          changed ++
            named(
              links: relinked?,
              depends_on: depends != [],
              state: moved?,
              assignees: taken?,
              agent: reassigned != [],
              claim: not moved? and new_claim?(held, work.claim, now)
            ),
        added: added,
        removed: removed
      }

      result = with_reassigned(result, reassigned)

      result = take_route(d, ctx, tx, work, result, blocking?, reason)

      :ok = d.idempotency.save(tx, key, result)
      result
    end

    # asked again under the lock: a repeat that waited for the first one answers as it did
    d.uow.in_areas(d.scope, locks, &once(d, &1, key, apply_change))
  end

  defp named(changes), do: for({what, true} <- changes, do: what)

  # what to wait for and what to stop waiting for, and the locks that takes (WK31)
  defp dependencies(d, area, cmd) do
    add = Declare.ids!(cmd[:add_depends_on])
    remove = cmd[:remove_depends_on] |> List.wrap() |> Enum.filter(&is_binary/1)
    why = if add ++ remove != [], do: why!(d, area, cmd[:reason])
    {add, remove, why, if(add == [], do: [area.id], else: [area.id, Declare.lock()])}
  end

  # the reason of a change of dependencies is kept with it, in a column of text
  defp why!(d, area, value) do
    reason = Support.reason!(value, false)

    if reason && String.contains?(reason, <<0>>),
      do: Context.fail!(:invalid_input, "reason has characters that cannot be stored")

    :ok = Support.forbidden!(d, area, [reason])
    reason
  end

  defp depend(_d, _actor, _tx, _work, {[], [], _said}), do: []

  defp depend(d, actor, tx, work, {add, remove, said}) do
    if not Work.open?(work),
      do:
        Context.fail!(
          :invalid_transition,
          "Work #{work.id} is #{work.state}: what a closed work waited for does not change"
        )

    Declare.run(d, actor, tx, work, add, remove, said)
  end

  # Starting a work that waits, asked of what this call leaves (WK33, WK43).
  defp waits!(d, actor, tx, %Work{state: :in_progress} = work, {:open, true}, call) do
    case Waiting.pending(d, work.id, tx) do
      [] -> work
      pending -> started_waiting!(d, actor, work, pending, call)
    end
  end

  defp waits!(_d, _actor, _tx, work, _moved, _call), do: work

  defp started_waiting!(d, actor, work, pending, {cmd, caller, opts}) do
    cond do
      cmd[:start_anyway] == true -> :ok
      Work.web?(caller) -> confirmed!(d, actor, work, pending, opts)
      true -> Context.fail!(:work_waiting, waiting_message(d, actor, work, pending))
    end

    Work.started_anyway(work)
  end

  # the screen that asks to confirm: only what the person was shown starts it
  defp confirmed!(d, actor, work, pending, %{confirm_waiting: seen}) do
    now = Waiting.shown(d, actor, pending)

    if not Waiting.same?(seen, now),
      do:
        Context.fail!(:work_waiting, waiting_message(d, actor, work, pending), %{waits_for: now})
  end

  defp confirmed!(_d, _actor, _work, _pending, _opts), do: :ok

  defp waiting_message(d, actor, work, pending) do
    {seen, unseen} =
      Enum.split_with(pending, fn {_dep, on} -> Waiting.seen?(d, actor, on) end)

    named = Enum.map(seen, fn {_dep, on} -> Declare.named(on) end)
    named = if unseen == [], do: named, else: named ++ ["a work you cannot see"]

    "Work #{work.id} waits for #{Enum.join(named, ", ")}: it starts when that is done. " <>
      "Send startAnyway: true only if the person asks to start it anyway."
  end

  # the ids stay in the event for who may read them: no feed gives them
  defp depends_event(_ctx, _tx, _work, []), do: :ok

  defp depends_event(ctx, tx, work, ids) do
    Context.emit(ctx, tx, "WorkDependenciesChanged", "work:#{work.id}", work.area, %{
      dependencies: ids
    })

    :ok
  end

  defp once(d, tx, key, apply_change), do: d.idempotency.get(tx, key) || apply_change.(tx)

  # when nothing of what was asked differs, the reason would be lost
  defp reason_kept!(nil, _altered), do: :ok

  defp reason_kept!(_reason, %{flags: flags, lists: lists}) do
    if Enum.any?(flags) or Enum.any?(lists, &(&1 != [])),
      do: :ok,
      else:
        Context.fail!(
          :invalid_input,
          "Nothing changes, so the reason would be lost: leave it as a note (work note)",
          %{reason_without_change: true}
        )
  end

  # Blocking a phase work takes the route of its phase (ADR-082).
  defp check_block!(_d, _work, false, _opts), do: :ok
  defp check_block!(d, work, true, opts), do: d.closing.check_block!(d, work, opts)

  defp take_route(_d, _ctx, _tx, _work, result, false, _reason), do: result

  defp take_route(d, ctx, tx, work, result, true, reason) do
    case d.closing.blocked(d, ctx, tx, work, reason) do
      nil -> result
      advance -> Map.put(result, :case, advance)
    end
  end

  # Who manages the work, and a holder of its role taking it: only that, nothing else in the call.
  defp may_change!(d, actor, work, cmd, caller, available) do
    if Support.manager?(d, actor, work) or not taking_role?(actor, work, cmd),
      do: Support.require_manager!(d, actor, work),
      else: may_take_role!(d, actor, work, cmd, caller, available)
  end

  defp taking_role?(actor, work, cmd),
    do: work.role in actor.roles and to_string(cmd[:state]) == "in_progress"

  defp may_take_role!(d, actor, work, cmd, caller, available) do
    now = Context.now(d)

    cond do
      Work.role_takeable?(work, actor.id, actor.roles, caller, now, available) ->
        only_taking!(cmd)

      work.state in [:open, :in_progress] ->
        :ok = Support.free!(work, actor.id, caller, now, available)

        Context.fail!(:work_reserved, "Work #{work.id} was taken by #{taker(work)}")

      true ->
        Support.require_manager!(d, actor, work)
    end
  end

  # from the web, which no lease refuses, an unassigned work may still be held by an agent
  defp taker(%Work{assignees: [], claim: %{actor_id: id}}), do: id
  defp taker(%Work{assignees: assignees}), do: Enum.map_join(assignees, ", ", & &1.id)

  defp only_taking!(cmd) do
    if Map.keys(Map.drop(cmd, [:request_id, :id, :state, :reason, :start_anyway])) != [],
      do: Context.fail!(:forbidden, "Take the work first: send only id and state"),
      else: :ok
  end

  defp take_role(work, actor, state, caller, now, available) do
    if to_string(state) == "in_progress" and
         Work.role_takeable?(work, actor.id, actor.roles, caller, now, available),
       do: {Work.take_role(work, actor.id, now), true},
       else: {work, false}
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

defmodule Tejente.Knowledge.Claims.Application.Undo do
  @moduledoc """
  The action `undo` of `decide` (ADR-135): the last decision of a claim, when it was an archive or a
  rejection of at most 7 days ago, is taken back. `Decide` checks who sees the claim and who may take that
  decision now; this says whether there is something to undo, and undoes it.

  An archived claim returns to the state its causes give, is found again and frees its dependents of that
  archive; what changed meanwhile in what it depends on gives it the causes the cascade would have given.
  A rejected proposal waits for its owner again, takes back each gap it answered that is still free and
  takes its example out of the guide. Who was told of the decision and still sees the claim is told.

  The last decision is looked at again inside the locks, so of two undos one writes. Nothing external is
  called while they are held: the embedding is asked first.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, SuspicionCause}

  @days 7
  @window @days * 86_400
  @cascade_links [:depends_on, :uses]
  # what, after an archive, can have given a cause to the claim or taken one away
  @since ~w(LinkCreated ClaimsMerged ClaimArchived VersionApproved ClaimRenewed ClaimExpired
            ClaimMarkedSuspect SuspicionCleared DisputeOpened)

  @type decision :: %{kind: :archive | :rejection, event: map(), until: DateTime.t()}

  @doc "The action whose permission undoing the decision of `claim` takes."
  @spec action_of(Claim.t()) :: :archive | :reject
  def action_of(%Claim{state: :rejected}), do: :reject
  def action_of(%Claim{}), do: :archive

  @doc """
  What `actor_id` could undo of the claim `id` right now, for the button of its page: `nil` when there is
  nothing, the time ran out or the actor may not. `by` and `at` are of the decision, `until` when it ends.
  """
  @spec available(Deps.t(), String.t(), map(), map()) ::
          {:ok, nil | %{kind: atom(), by: String.t(), at: DateTime.t(), until: DateTime.t()}}
          | {:error, DomainError.t()}
  def available(%Deps{} = d, actor_id, %{id: id}, _opts \\ %{}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      claim = d.claims.get(d.scope, id)

      with true <- Context.writable?(d),
           %Claim{} <- claim,
           true <- Context.can_see?(d, actor, claim),
           %{status: status} when status != :retiring <- d.areas.get(d.scope, claim.area),
           true <-
             d.access.can_decide?(d.scope, actor, claim.area, Atom.to_string(action_of(claim))),
           {:ok, decision} <- decision(d, claim) do
        %{event: event} = decision
        %{kind: decision.kind, by: event.actor, at: event.at, until: decision.until}
      else
        _ -> nil
      end
    end)
  end

  @doc "Runs inside `Decide`, after its checks of visibility and permission."
  def run(%Deps{} = d, %Context{} = ctx, claim, area, reason) do
    # both raise before anything is asked of a model
    decision = must_decision!(d, claim)
    Context.writable_area!(d, area)

    case decision.kind do
      :archive -> undo_archive(d, ctx, claim, area, reason)
      :rejection -> undo_rejection(d, ctx, claim, area, reason, decision)
    end
  end

  # ── what there is to undo ──────────────────────────────────────────────────────────────────

  defp decision(d, claim) do
    {:ok, must_decision!(d, claim)}
  rescue
    error in DomainError -> {:error, error}
  end

  defp must_decision!(d, %Claim{state: :rejected} = claim),
    do: recent!(d, claim, :rejection, last(d, claim, "ClaimRejected"))

  defp must_decision!(d, %Claim{state: :archived, merged_into: nil} = claim) do
    event = last(d, claim, "ClaimArchived")
    if event && event.data[:dispute], do: upheld!(claim)
    decision = recent!(d, claim, :archive, event)
    # asked last: it reads the streams of the claim's disputes
    if upheld_since?(d, claim, event), do: upheld!(claim)
    decision
  end

  defp must_decision!(d, %Claim{state: :archived} = claim) do
    if last(d, claim, "ClaimsMerged"),
      do: not_possible!(claim, "it was merged into another claim, which holds its links now"),
      else: not_possible!(claim, "it was a change that became a new version of its claim")
  end

  defp must_decision!(_d, claim),
    do:
      Context.fail!(
        :nothing_to_undo,
        "The last decision on #{claim.id} is not an archive or a rejection: it is #{claim.state}"
      )

  defp upheld!(claim),
    do:
      not_possible!(
        claim,
        "it was archived by upholding a dispute, which stays as it was decided"
      )

  # A dispute upheld when the claim was already archived confirms that archive: it writes no `ClaimArchived`,
  # so it is found by its resolution, written after the archive (DE27).
  defp upheld_since?(d, claim, archive),
    do:
      Enum.any?(resolved_since(d, claim, archive), fn {dispute, resolution} ->
        dispute.claim == claim.id and resolution.data[:outcome] == :upheld
      end)

  # The closed disputes of the claim resolved after `event`, oldest first, each with its resolution. Only
  # their streams are read.
  defp resolved_since(d, claim, event) do
    for %{open: false} = dispute <- d.disputes.involving(d.scope, [claim.id]),
        filter = %{stream: "dispute:#{dispute.id}", types: ["DisputeResolved"], from: event.at},
        resolution <- d.events.read(d.scope, filter),
        do: {dispute, resolution}
  end

  defp recent!(d, claim, kind, event) do
    if is_nil(event) or is_nil(event.data[:previous]),
      do:
        not_possible!(
          claim,
          "it was decided before undo existed, so its previous state is unknown"
        )

    until = DateTime.add(event.at, @window, :second)

    if DateTime.compare(Context.now(d), until) == :gt,
      do:
        Context.fail!(
          :undo_expired,
          "#{claim.id} was decided more than #{@days} days ago: it cannot be undone"
        )

    %{kind: kind, event: event, until: until}
  end

  defp not_possible!(claim, why),
    do: Context.fail!(:undo_not_possible, "#{claim.id} cannot be undone: #{why}")

  defp last(d, claim, type),
    do:
      d.events.read(d.scope, %{stream: "claim:#{claim.id}", types: [type]})
      |> Enum.to_list()
      |> List.last()

  # The events written after `event`, of `types`, in order.
  defp since(d, event, types) do
    d.events.read(d.scope, %{from: event.at, types: Enum.uniq([event.type | types])})
    |> Enum.drop_while(&(&1.id != event.id))
    |> Enum.drop(1)
  end

  # The events written before `event`, of the types of `@since` and its own.
  defp before(d, event),
    do:
      d.events.read(d.scope, %{types: Enum.uniq([event.type | @since])})
      |> Enum.take_while(&(&1.id != event.id))

  # ── an archive ─────────────────────────────────────────────────────────────────────────────

  defp undo_archive(d, ctx, claim, area, reason) do
    # before locking (ADR-009): the embedding, as the text of an archived claim does not change, and what
    # was already written and will not change, the events before the archive and who was told of it
    [vector] = Context.embed!(d, [claim.text], :document)
    %{event: seen_event} = must_decision!(d, claim)
    earlier = before(d, seen_event)
    notified = notified(d, told(d, claim.id, seen_event, since(d, seen_event, @since)))

    Cascade.with_lock(
      d,
      area.id,
      claim.id,
      fn tx, locked ->
        fresh = Context.must_claim(d, claim.id, tx)
        %{event: event} = must_decision!(d, fresh)
        after_ = since(d, event, @since)
        # another archive meanwhile: its past is another
        past = if event.id == seen_event.id, do: earlier, else: before(d, event)

        restored =
          fresh
          |> Claim.unarchive(state_before(d, fresh, event), disputed?(d, fresh))
          |> Context.ok!()
          |> then(
            &Enum.reduce(meanwhile(d, fresh, event, past ++ [event | after_]), &1, fn c, acc ->
              Claim.add_suspicion(acc, c)
            end)
          )

        :ok = d.claims.save(tx, restored)
        Context.index_claim(d, tx, restored, vector)

        ev =
          Context.emit(ctx, tx, "ClaimArchiveUndone", "claim:#{claim.id}", area.id, %{
            reason: reason,
            undoes: event.id,
            state: restored.state
          })

        rectify(
          ctx,
          tx,
          restored,
          ev,
          {told(d, claim.id, event, after_), notified},
          "The archive of #{claim.id} was undone: #{reason}"
        )

        suspect(ctx, tx, restored, restored.suspicion_causes -- fresh.suspicion_causes)

        cleared =
          Cascade.clear_dependents(ctx, tx, claim.id, locked, fn cause ->
            cause.root == claim.id and cause.origin == :archive
          end)

        cleared = seen(d, ctx.actor, cleared)

        %{
          effects:
            ["#{claim.id} restored (#{restored.state})"] ++
              Enum.map(cleared, &"#{&1.id} cause removed"),
          reached: cleared
        }
      end,
      # the links walked for what changed meanwhile are not reshaped under it (ADR-017)
      [Context.graph_lock()]
    )
  end

  # `ClaimArchived` says `disputed` of one archived while disputed. Once that dispute is closed, what it had
  # before it is in the record of the dispute: an expired one comes back expired (DE21).
  defp state_before(d, claim, %{data: %{previous: :disputed}} = archive) do
    closed =
      for {%{type: type} = dispute, _} <- resolved_since(d, claim, archive),
          type != :duplicate,
          do: dispute

    case List.last(closed) do
      nil -> :disputed
      %{claim: id} = dispute when id == claim.id -> dispute.previous_state
      dispute -> dispute.against_previous_state
    end
  end

  defp state_before(_d, _claim, %{data: %{previous: previous}}), do: previous

  defp disputed?(d, claim),
    do:
      d.disputes.find_open_involving(d.scope, claim.id)
      |> Enum.any?(&(&1.type != :duplicate))

  # Events of a deleted claim keep their place in the log with no data (EN21): they say nothing here. No
  # event, old or emptied, may stop an undo: what it may lack is read as absent.
  # The causes the cascade would have given the claim, had it not been archived: the events of the network
  # are walked again, keeping the links as they were at each one (all of them are written with
  # `LinkCreated`, and a merge moves them) and what each claim held, which is what a new link passes on.
  # A cause counts while it has not been lifted at its root.
  defp meanwhile(d, claim, archive, events) do
    past = %{links: %{}, holds: %{}, expired: MapSet.new(), disputes: [], got: [], since: false}

    walked =
      events
      |> Enum.with_index()
      |> Enum.reduce(past, fn {event, i}, past ->
        if event.id == archive.id,
          do: %{past | since: true},
          else: happened(past, event, i, {claim.id, d.config.max_cascade_depth})
      end)

    renewed =
      for {%{type: "ClaimRenewed", stream: "claim:" <> id}, i} <- Enum.with_index(events),
          into: %{},
          do: {id, i}

    walked.got
    |> Enum.reverse()
    |> Enum.reject(fn {cause, i} ->
      cause.root == claim.id or lifted?(d, cause, i, renewed)
    end)
    |> Enum.map(&elem(&1, 0))
  end

  defp lifted?(d, %{origin: :dispute, ref: id}, _i, _renewed),
    do: not match?(%{open: true}, d.disputes.get(d.scope, id))

  defp lifted?(d, %{origin: :archive, root: id}, _i, _renewed),
    do: not match?(%{state: :archived, merged_into: nil}, d.claims.get(d.scope, id))

  defp lifted?(_d, %{root: id}, i, renewed), do: Map.get(renewed, id, -1) > i

  defp happened(past, %{data: %{purged: true}}, _i, _of), do: past

  defp happened(
         past,
         %{type: "LinkCreated", data: %{from: from, to: to, type: type}},
         i,
         of
       )
       when type in @cascade_links do
    reached? = past.since and below?(past, from, of)
    past = update_in(past.links, &add(&1, from, [to]))
    if reached?, do: got(past, passed(past, to), i), else: past
  end

  defp happened(past, %{type: "ClaimsMerged", stream: "claim:" <> id, data: %{into: into}}, _, _)
       when is_binary(into),
       do: %{past | links: repoint(past.links, id, into)}

  defp happened(past, %{type: "ClaimMarkedSuspect", stream: "claim:" <> id, data: data}, i, of) do
    causes = causes_in(data)
    past = update_in(past.holds, &add(&1, id, causes))
    # what an undo gives the claim it brings back is never passed down
    if data[:returned], do: past, else: reaching(past, id, causes, i, of)
  end

  defp happened(past, %{type: "SuspicionCleared", stream: "claim:" <> id, data: data}, _, _),
    do: update_in(past.holds[id], &(List.wrap(&1) -- List.wrap(data[:removed])))

  # a new version or a renewal clears what its own claim holds, not what it passed on
  defp happened(past, %{type: "VersionApproved", stream: "claim:" <> id, data: data}, i, of) do
    past = %{past | holds: Map.delete(past.holds, id), expired: MapSet.delete(past.expired, id)}
    ref = data[:version] && "v#{data[:version]}"
    reaching(past, id, [SuspicionCause.new(id, :change, ref)], i, of)
  end

  defp happened(past, %{type: "ClaimRenewed", stream: "claim:" <> id}, _, _),
    do: %{past | holds: Map.delete(past.holds, id), expired: MapSet.delete(past.expired, id)}

  defp happened(past, %{type: "ClaimExpired", stream: "claim:" <> id}, i, of) do
    past = update_in(past.expired, &MapSet.put(&1, id))
    reaching(past, id, [SuspicionCause.new(id, :expiry)], i, of)
  end

  defp happened(past, %{type: "ClaimArchived", stream: "claim:" <> id}, i, of),
    do: reaching(past, id, [SuspicionCause.new(id, :archive)], i, of)

  defp happened(past, %{type: "DisputeOpened", stream: "dispute:" <> id, data: data}, i, of) do
    roots =
      if data[:type] == :duplicate,
        do: [],
        else: Enum.filter([data[:claim], data[:against]], &is_binary/1)

    Enum.reduce(roots, past, fn root, past ->
      cause = SuspicionCause.new(root, :dispute, id)
      past = update_in(past.disputes, &[cause | &1])
      reaching(past, root, [cause], i, of)
    end)
  end

  defp happened(past, _event, _i, _of), do: past

  # what happened to `id` since the archive reaches the claim when `id` was below it then
  defp reaching(past, id, causes, i, {claim, _} = of),
    do:
      if(past.since and id != claim and below?(past, id, of),
        do: got(past, causes, i),
        else: past
      )

  defp got(past, causes, i), do: %{past | got: Enum.reduce(causes, past.got, &[{&1, i} | &2])}

  # what a link to `id` passes on (`Cascade.causes_of/3`)
  defp passed(past, id) do
    expiry = if id in past.expired, do: [SuspicionCause.new(id, :expiry)], else: []
    Map.get(past.holds, id, []) ++ expiry ++ Enum.filter(past.disputes, &(&1.root == id))
  end

  # whether `id` is the claim or something it depends on, as deep as a cascade goes
  defp below?(past, id, {claim, depth}),
    do: reaches?(past.links, [claim], MapSet.new([claim]), id, depth)

  # level by level, each node once: many paths may lead to the same one
  defp reaches?(links, level, seen, id, depth) do
    cond do
      id in level ->
        true

      depth == 0 or level == [] ->
        false

      true ->
        next =
          level
          |> Enum.flat_map(&Map.get(links, &1, []))
          |> Enum.uniq()
          |> Enum.reject(&(&1 in seen))

        reaches?(links, next, Enum.into(next, seen), id, depth - 1)
    end
  end

  defp add(map, key, values), do: Map.update(map, key, values, &Enum.uniq(&1 ++ values))

  defp repoint(links, merged, into) do
    {own, rest} = Map.pop(links, merged, [])

    rest
    |> add(into, own)
    |> Map.new(fn {from, tos} ->
      {from,
       tos |> Enum.map(&if(&1 == merged, do: into, else: &1)) |> Enum.uniq() |> List.delete(from)}
    end)
  end

  # a claim marked suspect because `id` was archived: its owner was told of the archive
  defp of_archive?(%{type: "ClaimMarkedSuspect", data: data}, id) do
    Enum.any?(causes_in(data), &(&1.root == id and &1.origin == :archive))
  end

  defp of_archive?(_event, _id), do: false

  defp causes_in(data),
    do: for(%SuspicionCause{} = c <- List.wrap(data[:cause]) ++ List.wrap(data[:causes]), do: c)

  # The owner hears that it came back suspect. Nothing of why is named: they may not see it.
  defp suspect(_ctx, _tx, _claim, []), do: :ok

  defp suspect(ctx, tx, claim, causes) do
    ev =
      Context.emit(ctx, tx, "ClaimMarkedSuspect", "claim:#{claim.id}", claim.area, %{
        causes: causes,
        returned: true
      })

    Context.notify(
      ctx,
      tx,
      claim.owner,
      ev,
      "#{claim.id} needs review: something it depends on changed while it was archived",
      claim.id
    )
  end

  # ── a rejection ────────────────────────────────────────────────────────────────────────────

  defp undo_rejection(d, ctx, claim, area, reason, decision) do
    gap_ids =
      for %{data: %{rejected: rejected}, stream: "gap:" <> id} <-
            since(d, decision.event, ["GapReopened"]),
          rejected == claim.id,
          do: id

    notified = notified(d, [decision.event.id])

    with_gap_areas(d, area, gap_ids, 0, fn tx, locked ->
      fresh = Context.must_claim(d, claim.id, tx)
      %{event: event} = must_decision!(d, fresh)
      restored = Context.ok!(Claim.unreject(fresh))
      :ok = d.claims.save(tx, restored)
      gaps = Enum.flat_map(gap_ids, &give_back(d, ctx, tx, locked, claim.id, &1))
      :ok = d.guides.remove_examples(tx, area.id, claim.id)

      ev =
        Context.emit(ctx, tx, "ClaimRejectionUndone", "claim:#{claim.id}", area.id, %{
          reason: reason,
          undoes: event.id
        })

      summary =
        "Your proposal #{claim.id} waits for review again, its rejection was undone: #{reason}"

      rectify(ctx, tx, restored, ev, {[event.id], notified}, summary)

      ["#{claim.id} proposed again" | gap_effects(d, ctx.actor, claim.id, gaps)] ++
        base_effects(d, ctx.actor, restored)
    end)
  end

  # A change that waits again may no longer fit its claim: it is said, and left to who decides.
  # Read with the scope: it only says something, and its area may not be locked.
  defp base_effects(d, actor, %{kind: kind, about: about} = change)
       when kind in [:change, :move] do
    base = d.claims.get(d.scope, about)

    cond do
      is_nil(base) or not Context.can_see?(d, actor, base) ->
        []

      base.state not in [:active, :suspect, :expired] ->
        ["#{change.id} changes #{about}, which is #{base.state} now"]

      newer_version?(d, change, base) ->
        [
          "#{change.id} changes #{about}, which has a newer version (v#{base.version}) " <>
            "than the one it was written on"
        ]

      true ->
        []
    end
  end

  defp base_effects(_d, _actor, _claim), do: []

  defp newer_version?(d, change, base) do
    case last(d, change, "ProposalCreated") do
      nil ->
        false

      proposed ->
        Enum.any?(
          since(d, proposed, ["VersionApproved"]),
          &(&1.type == "VersionApproved" and &1.stream == "claim:#{base.id}")
        )
    end
  end

  # a gap the decider does not see is not named (DE33)
  defp gap_effects(d, actor, claim, gaps) do
    for {gap, back?} <- gaps, is_nil(gap.area) or Context.can_see_area?(d, actor, gap.area) do
      if back?,
        do: "#{gap.id} waits for it again",
        else: "#{gap.id} is left as it is: #{claim} returns without it"
    end
  end

  # A gap is written under the lock of its area, which `update_gap` may change: then it starts again.
  defp with_gap_areas(d, area, gap_ids, attempt, work) do
    areas = for id <- gap_ids, gap = d.gaps.get(d.scope, id), gap.area, do: gap.area
    Cascade.with_lock(d, area.id, nil, work, areas)
  rescue
    error in Cascade.ScopeChangedError ->
      if attempt < d.config.max_lock_retries,
        do: with_gap_areas(d, area, gap_ids, attempt + 1, work),
        else: reraise(error, __STACKTRACE__)
  end

  # `[{gap, back?}]`: it waits for the proposal again when it is open with no other one.
  defp give_back(d, ctx, tx, locked, claim, id) do
    case d.gaps.get(tx, id) do
      nil ->
        []

      %{area: area} = gap ->
        if area && not MapSet.member?(locked, area), do: raise(Cascade.ScopeChangedError)

        if gap.state == :open and is_nil(gap.proposal) do
          :ok = d.gaps.save(tx, %{gap | state: :proposed, proposal: claim})
          Context.emit(ctx, tx, "GapProposed", "gap:#{id}", area, %{proposal: claim})
          [{gap, true}]
        else
          [{gap, false}]
        end
    end
  end

  # ── who was told ───────────────────────────────────────────────────────────────────────────

  # the events whose notices a rectification answers: the decision and what its archive made suspect
  defp told(_d, claim, event, after_),
    do: [event.id | for(e <- after_, of_archive?(e, claim), do: e.id)]

  # `{events, who was told of them}`. The outbox is large: it is looked through before the locks.
  defp notified(d, events),
    do: {events, d.outbox.of_events(d.scope, events) |> Enum.map(& &1.recipient)}

  # One notice to each who got one of the decision and still sees the claim (DE31).
  defp rectify(%Context{deps: d} = ctx, tx, claim, event, {told, {seen, recipients}}, summary) do
    # only what was written between the look and the locks is looked for again
    recipients =
      cond do
        seen -- told != [] -> elem(notified(d, told), 1)
        told -- seen != [] -> recipients ++ elem(notified(d, told -- seen), 1)
        true -> recipients
      end

    for recipient <- Enum.uniq(recipients), sees?(d, recipient, claim) do
      Context.notify(ctx, tx, recipient, event, summary, claim.id)
    end

    :ok
  end

  # a role is who holds it
  defp sees?(d, "role:" <> _ = role, claim),
    do: Context.can_see?(d, %{id: role, kind: :person, roles: [role]}, claim)

  defp sees?(d, id, claim) do
    actor = Context.resolve(d, id)
    actor != nil and Context.can_see?(d, actor, claim)
  end

  defp seen(d, actor, ids) do
    found = d.scope |> d.claims.get_many(ids) |> Map.new(&{&1.id, &1})
    for id <- ids, claim = found[id], Context.can_see?(d, actor, claim), do: claim
  end
end

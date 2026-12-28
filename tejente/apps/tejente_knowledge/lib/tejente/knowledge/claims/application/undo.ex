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
  @since ~w(ClaimArchived VersionApproved ClaimRenewed ClaimExpired ClaimMarkedSuspect DisputeOpened
            ClaimsMerged)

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

    if event && event.data[:dispute],
      do:
        not_possible!(
          claim,
          "it was archived by upholding a dispute, which stays as it was decided"
        )

    recent!(d, claim, :archive, event)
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

  # ── an archive ─────────────────────────────────────────────────────────────────────────────

  defp undo_archive(d, ctx, claim, area, reason) do
    # before locking (ADR-009); the text of an archived claim does not change
    [vector] = Context.embed!(d, [claim.text], :document)

    Cascade.with_lock(
      d,
      area.id,
      claim.id,
      fn tx, locked ->
        fresh = Context.must_claim(d, claim.id, tx)
        %{event: event} = must_decision!(d, fresh)
        after_ = since(d, event, @since)

        restored =
          fresh
          |> Claim.unarchive(event.data.previous, disputed?(d, fresh))
          |> Context.ok!()
          |> then(
            &Enum.reduce(meanwhile(d, fresh, after_), &1, fn c, acc ->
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

        told = [event.id | for(e <- after_, of_archive?(e, claim.id), do: e.id)]

        rectify(ctx, tx, restored, ev, told, "The archive of #{claim.id} was undone: #{reason}")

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

  defp disputed?(d, claim),
    do:
      d.disputes.find_open_involving(d.scope, claim.id)
      |> Enum.any?(&(&1.type != :duplicate))

  # The causes the cascade gives the claim for what happened, since it was archived, in what it depends on,
  # directly or further down. Read with the scope: the locks of the claim's area already hold back every
  # cascade that could reach it.
  defp meanwhile(d, claim, events) do
    walk = %{direction: :up, depth: d.config.max_cascade_depth, types: @cascade_links}

    ancestors =
      for step <- d.graph.walk(d.scope, claim.id, walk), into: MapSet.new(), do: step.node

    # one merged away since: its links are on the survivor, what happened to it before still counts
    ancestors =
      events
      |> Enum.reverse()
      |> Enum.reduce(ancestors, fn
        %{type: "ClaimsMerged", stream: "claim:" <> id, data: %{into: into}}, acc ->
          if into in acc, do: MapSet.put(acc, id), else: acc

        _, acc ->
          acc
      end)
      |> MapSet.delete(claim.id)

    streams = Enum.group_by(events, & &1.stream)
    opened = Enum.filter(events, &(&1.type == "DisputeOpened"))

    d.claims.get_many(d.scope, MapSet.to_list(ancestors))
    |> Enum.flat_map(&causes_since(d, &1, Map.get(streams, "claim:#{&1.id}", []), opened))
    |> Enum.reject(&(&1.root == claim.id))
  end

  defp causes_since(d, root, own, opened) do
    # a renewal takes back every cause of its claim but those of disputes
    current =
      own
      |> Enum.reverse()
      |> Enum.take_while(&(&1.type != "ClaimRenewed"))
      |> Enum.reverse()

    changed =
      for %{type: "VersionApproved", data: %{version: v}} <- current,
          do: SuspicionCause.new(root.id, :change, "v#{v}")

    gone =
      if root.state == :archived and is_nil(root.merged_into) and has?(current, "ClaimArchived"),
        do: [SuspicionCause.new(root.id, :archive)],
        else: []

    expired =
      if has?(current, "ClaimExpired"), do: [SuspicionCause.new(root.id, :expiry)], else: []

    # what it says itself: a changed source, and what a new link passed on to it
    held =
      for %{type: "ClaimMarkedSuspect", data: data} <- current,
          cause <- List.wrap(data[:cause]) ++ List.wrap(data[:causes]),
          Enum.any?(root.suspicion_causes, &SuspicionCause.same?(&1, cause)),
          do: cause

    changed ++ gone ++ expired ++ held ++ disputes_since(d, root, opened)
  end

  defp has?(events, type), do: Enum.any?(events, &(&1.type == type))

  defp disputes_since(d, root, opened) do
    for %{data: data, stream: "dispute:" <> id} <- opened,
        data[:type] != :duplicate and root.id in [data[:claim], data[:against]],
        match?(%{open: true}, d.disputes.get(d.scope, id)),
        do: SuspicionCause.new(root.id, :dispute, id)
  end

  # a claim marked suspect because `id` was archived: its owner was told of the archive
  defp of_archive?(%{type: "ClaimMarkedSuspect", data: data}, id) do
    Enum.any?(
      List.wrap(data[:cause]) ++ List.wrap(data[:causes]),
      &(&1.root == id and &1.origin == :archive)
    )
  end

  defp of_archive?(_event, _id), do: false

  # The owner hears that it came back suspect. Nothing of why is named: they may not see it.
  defp suspect(_ctx, _tx, _claim, []), do: :ok

  defp suspect(ctx, tx, claim, causes) do
    ev =
      Context.emit(ctx, tx, "ClaimMarkedSuspect", "claim:#{claim.id}", claim.area, %{
        causes: causes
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

      rectify(ctx, tx, restored, ev, [event.id], summary)

      ["#{claim.id} proposed again" | gap_effects(d, ctx.actor, claim.id, gaps)]
    end)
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

  # One notice to each who got one of the decision and still sees the claim (DE31).
  defp rectify(%Context{deps: d} = ctx, tx, claim, event, told, summary) do
    recipients = d.outbox.of_events(d.scope, told) |> Enum.map(& &1.recipient) |> Enum.uniq()

    for recipient <- recipients, sees?(d, recipient, claim) do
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

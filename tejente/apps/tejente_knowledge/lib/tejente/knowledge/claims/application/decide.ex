defmodule Tejente.Knowledge.Claims.Application.Decide do
  @moduledoc """
  decide: the only use case that makes something active or stops it being active
  (besides direct publication in open areas, timers and cascades).

  Batches are not all-or-nothing: each item runs in its own transaction, and
  its result says whether it applied (`ok`), what it did (`effects`) or why it
  failed (`error: %{code, message}`; any non-domain failure is `:internal_error`).

  `cmd` (snake_case): `request_id`, `ids`, `except`,
  `action` (`:approve | :reject | :renew | :archive | :merge | :close_gap | :undo`),
  `reason` (required for reject, archive and undo), `valid_until`,
  `close_reason`, `pointer` (active pointer claim, required when `close_reason`
  is `:live_data`) and `merge_into` (surviving claim, required for merge).

  A pointer (`pointer_…`) and a change of the instructions of one (`ptrr_…`, ADR-061) are decided the same way,
  one by one, by the owner of the area, and found only by whoever sees the area and the destination of the pointer.

  A skill version (`skillv_…`, ADR-058) is one more thing to decide: `approve` makes it `approved`, `reject`
  (with a reason) `rejected`, both with the policy of its area; it is decided one by one, never in a batch.

  A version of a workflow template (`wfv_…`, ADR-080) is decided the same way, one by one, by the owner of the area.

  An access request (`areq_…`, ADR-069) is one more thing to decide, one by one and never in a batch: `approve`
  creates the grant (`valid_until` sets its end), `reject` needs a reason; who asked never decides it.

  `undo` puts back the last decision of a claim when it was an archive or a rejection of the last 7 days
  (`Claims.Application.Undo`, ADR-135); it takes the permission of that decision.

  `effects` names only what the actor sees; what happens to the rest happens all the same (DE19). An item of
  an action that can reach other claims (approve, renew, archive or merge on a claim, approve or archive on a
  dispute) also has `by_area`, how many of the claims named as reached are in each area, and `notice`, which
  is always the same.

  `dry_run` (anything but `false` or nothing) simulates a claim, a dispute or a gap (ADR-134): each id runs
  its real decision, alone, in a transaction that is undone. The `requestId` is neither read nor stored, a
  missing reason does not stop it (`needs_reason: true`), and the answer says `dry_run: true`.

  Returns `{:ok, %{results: [item]}}`, or `{:error, %DomainError{}}` for an
  unknown actor.
  """
  alias Tejente.Knowledge.AccessRequests.Application.Decision, as: AccessDecision
  alias Tejente.Knowledge.Claims.Application.Undo
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Pointers.Application.Decision, as: PointerDecision
  alias Tejente.Knowledge.Pointers.Application.Support, as: PointerSupport
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Deps, Publish}
  alias Tejente.Knowledge.Shared.Application.{SimilarGaps, Simulation}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, SuspicionCause, TargetKind, TtlPolicy}
  alias Tejente.Knowledge.Skills.Application.Rollout
  alias Tejente.Knowledge.Skills.Application.Support, as: SkillSupport
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}
  alias Tejente.Knowledge.Workflows.Application.Decision, as: WorkflowDecision

  @notice "There may be other claims affected that you cannot see."
  @link_types [:depends_on, :uses, :applies, :translates]
  # what a simulation takes; an id of no kind fails as it does when deciding
  @simulable [:claim, :dispute, :gap, nil]

  @spec run(Deps.t(), String.t(), map(), map()) ::
          {:ok, %{results: [map()]}} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> decide(d, actor_id, cmd) end)

  @doc "DQ4: whether the proposal `id` may be approved together with others."
  def batchable?(%Deps{} = d, id),
    do: not one_by_one?(d, TargetKind.kind_of(id), id)

  # whatever is not a clear no writes nothing
  defp simulate?(cmd), do: cmd[:dry_run] not in [nil, false]

  defp decide(d, actor_id, cmd) do
    if simulate?(cmd),
      do: decide_new(d, actor_id, cmd),
      else: decide_once(d, actor_id, cmd)
  end

  defp decide_once(d, actor_id, cmd) do
    key = Context.idempotency_key("decide", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil ->
        result = decide_new(d, actor_id, cmd)
        :ok = d.idempotency.save(d.scope, key, result)
        result

      previous ->
        previous
    end
  end

  defp decide_new(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    ids!(cmd)
    ids = Enum.reject(cmd.ids, &(&1 in (cmd[:except] || [])))
    # before anything looks an id up: the answer is the same whether it exists or not
    if simulate?(cmd), do: simulable!(ids)
    batch!(d, actor, cmd.action, Enum.uniq(ids))
    results = for id <- ids, do: decide_item(d, actor, cmd, id)

    if simulate?(cmd),
      do: %{results: results, dry_run: true},
      else: %{results: results}
  end

  defp simulable!(ids) do
    case Enum.reject(ids, &(TargetKind.kind_of(&1) in @simulable)) do
      [] ->
        :ok

      refused ->
        Context.fail!(
          :invalid_input,
          "dryRun only simulates claims, disputes and gaps. Decide without it: " <>
            Enum.join(refused, ", ")
        )
    end
  end

  # A batch with nothing to decide is not a success: it is a call that forgot the list (ADR-049).
  defp ids!(cmd) do
    ids = cmd[:ids]

    if not is_list(ids) or ids == [] do
      Context.fail!(
        :invalid_input,
        ~s(decide needs ids: send ids: ["claim_…"], a list; for one claim, a list of one)
      )
    end
  end

  # DQ4: several approvals at once are only for new claims nothing depends on. A change, a move or a
  # dispute is decided one by one. What cannot be approved anyway keeps its own error.
  # AR4: an access is given or refused one at a time, whatever the action.
  defp batch!(d, actor, action, [_, _ | _] = ids) do
    case Enum.filter(ids, &(TargetKind.kind_of(&1) == :access_request)) do
      [] ->
        approvals!(d, actor, action, ids)

      requests ->
        Context.fail!(
          :invalid_input,
          "Access requests are decided one by one. Decide alone: #{Enum.join(requests, ", ")}"
        )
    end
  end

  defp batch!(_d, _actor, _action, _ids), do: :ok

  defp approvals!(d, actor, :approve, ids) do
    case Enum.filter(
           ids,
           &(not hidden?(d, actor, &1, :approve) and one_by_one?(d, TargetKind.kind_of(&1), &1))
         ) do
      [] ->
        :ok

      refused ->
        Context.fail!(
          :invalid_input,
          "A batch approval only takes new claims that nothing depends on. " <>
            "Approve one by one: #{Enum.join(refused, ", ")}"
        )
    end
  end

  defp approvals!(_d, _actor, _action, _ids), do: :ok

  # A pointer and an access request are hidden by their own modules.
  defp refuse_hidden!(d, actor, action, id) do
    kind = TargetKind.kind_of(id)

    if kind in [:claim, :dispute, :gap, :skill_version] and hidden?(d, actor, id, action),
      do: not_found!(kind, id)
  end

  # What nobody sees does not exist (ADR-025, SPRINT-034): a target of an area that the actor neither sees,
  # nor decides in, nor is named by (its owner role or a delegation) answers `not_found`, as a missing one.
  # Who the area names knows it is there and is told that they may not.
  defp hidden?(d, actor, id, action) do
    case target(d, TargetKind.kind_of(id), id) do
      nil ->
        false

      {area, seen} ->
        not (seen.(actor) or d.access.can_decide?(d.scope, actor, area, Atom.to_string(action)) or
               named?(d, actor, area))
    end
  end

  defp named?(d, actor, area_id) do
    case d.areas.get(d.scope, area_id) do
      nil ->
        false

      area ->
        area.owner in actor.roles or Enum.any?(area.policy.delegations, &(&1.to == actor.id))
    end
  end

  # `{area, seen?}` of a target that exists and belongs to an area, else nil.
  defp target(d, :claim, id) do
    with %{} = claim <- d.claims.get(d.scope, id),
         do: {claim.area, &Context.can_see?(d, &1, claim)}
  end

  defp target(d, :dispute, id) do
    with %{} = dispute <- d.disputes.get(d.scope, id), do: target(d, :claim, dispute.claim)
  end

  defp target(d, :gap, id) do
    case d.gaps.get(d.scope, id) do
      %{area: area} when is_binary(area) -> {area, &Context.can_see_area?(d, &1, area)}
      _none_or_unassigned -> nil
    end
  end

  # only for the batch check: a hidden one is not named there; alone, its module answers
  defp target(d, kind, id) when kind in [:pointer, :pointer_revision] do
    with %{} = found <- pointer_of(d, kind, id),
         do: {found.area, &PointerSupport.visible?(d, &1, found, d.scope)}
  end

  defp target(d, :workflow_version, id), do: WorkflowDecision.target(d, id)

  defp target(d, :skill_version, id) do
    with %{area: area} <- d.skills.get_version(d.scope, id),
         do: {area, &Context.can_see_area?(d, &1, area)}
  end

  defp target(_d, _kind, _id), do: nil

  defp pointer_of(d, :pointer, id), do: d.pointers.get(d.scope, id)

  defp pointer_of(d, :pointer_revision, id) do
    with %{pointer_id: pointer} <- d.pointers.get_revision(d.scope, id),
         do: d.pointers.get(d.scope, pointer)
  end

  defp one_by_one?(d, :dispute, id), do: d.disputes.get(d.scope, id) != nil

  # a skill carries code: nobody approves it by the dozen (SK5)
  defp one_by_one?(d, :skill_version, id), do: d.skills.get_version(d.scope, id) != nil

  # a pointer is a channel of instructions for agents, and a change of them too: one by one (PT13)
  defp one_by_one?(d, :pointer, id), do: d.pointers.get(d.scope, id) != nil
  defp one_by_one?(d, :pointer_revision, id), do: d.pointers.get_revision(d.scope, id) != nil

  # a workflow is instructions for agents too (ADR-080)
  defp one_by_one?(d, :workflow_version, id), do: d.workflows.get_version(d.scope, id) != nil

  defp one_by_one?(d, :claim, id) do
    case d.claims.get(d.scope, id) do
      %{state: :proposed, kind: kind} when kind in [:change, :move] -> true
      %{state: :proposed} -> depended_on?(d, id)
      _ -> false
    end
  end

  defp one_by_one?(_d, _kind, _id), do: false

  defp depended_on?(d, id) do
    walk = %{direction: :down, depth: 1, types: [:depends_on, :uses]}
    d.graph.walk(d.scope, id, walk) != []
  end

  defp decide_item(d, actor, cmd, id) do
    decided = &decide_one(&1, Context.new(&1, actor), cmd, id)
    outcome = if simulate?(cmd), do: Simulation.run(d, decided), else: decided.(d)
    item(cmd, id, outcome)
  rescue
    e in DomainError ->
      %{id: id, ok: false, effects: [], error: %{code: e.code, message: e.message}}

    e ->
      %{
        id: id,
        ok: false,
        effects: [],
        error: %{code: :internal_error, message: Exception.message(e)}
      }
  end

  # What can reach other claims says so the same way whether it reached any, seen or not (DE18).
  defp item(cmd, id, %{effects: effects, reached: reached}) do
    item(cmd, id, effects)
    |> Map.merge(%{by_area: by_area(reached), notice: @notice})
  end

  defp item(cmd, id, effects) do
    item = %{id: id, ok: true, effects: effects}

    if simulate?(cmd) and cmd.action in [:reject, :archive, :undo] and blank?(cmd[:reason]),
      do: Map.put(item, :needs_reason, true),
      else: item
  end

  defp by_area(claims) do
    claims
    |> Enum.uniq_by(& &1.id)
    |> Enum.frequencies_by(& &1.area)
    |> Enum.sort()
    |> Enum.map(fn {area, n} -> %{area: area, claims: n} end)
  end

  # The claims of `ids` the actor sees, in their order. The rest is neither named nor counted (DE19).
  # Read with the scope: inside the unit of work it sees what the transaction wrote and, unlike a read with
  # `tx`, locks no row, so what a decision holds is what it held before it said this.
  defp seen_claims(d, actor, ids) do
    found = d.scope |> d.claims.get_many(ids) |> Map.new(&{&1.id, &1})

    for id <- ids, claim = found[id], Context.can_see?(d, actor, claim), do: claim
  end

  defp sees_claim?(d, actor, id), do: seen_claims(d, actor, [id]) != []

  defp decide_one(d, ctx, cmd, id) do
    refuse_hidden!(d, ctx.actor, cmd.action, id)

    case TargetKind.kind_of(id) do
      :claim ->
        on_claim(d, ctx, cmd, Context.must_claim(d, id))

      kind when kind in [:dispute, :gap, :skill_version] ->
        not_a_claim(d, ctx, cmd, kind, id)

      kind when kind in [:pointer, :pointer_revision, :access_request, :workflow_version] ->
        decision(kind).run(d, ctx, cmd, id)

      nil ->
        Context.fail!(:unknown_target, "Cannot decide on #{id}")
    end
  end

  # only a claim is undone (ADR-135)
  defp not_a_claim(d, _ctx, %{action: :undo}, kind, id), do: nothing_of_a_claim(d, kind, id)

  defp not_a_claim(d, ctx, cmd, :dispute, id),
    do: on_dispute(d, ctx, cmd, d.disputes.get(d.scope, id) || not_found!(:dispute, id))

  defp not_a_claim(d, ctx, cmd, :gap, id),
    do: on_gap(d, ctx, cmd, d.gaps.get(d.scope, id) || not_found!(:gap, id))

  defp not_a_claim(d, ctx, cmd, :skill_version, id), do: on_skill_version(d, ctx, cmd, id)

  @names %{claim: "Claim", dispute: "Dispute", gap: "Gap", skill_version: "Skill version"}

  defp not_found!(kind, id), do: Context.fail!(:not_found, "#{@names[kind]} #{id} not found")

  # One that is not there is told as for any other action, so the answer does not say whether it is.
  defp nothing_of_a_claim(d, kind, id) do
    store = %{dispute: d.disputes, gap: d.gaps}[kind]
    found = if store, do: store.get(d.scope, id), else: d.skills.get_version(d.scope, id)
    if !found, do: not_found!(kind, id)

    Context.fail!(:invalid_action, ~s("undo" only applies to a claim: an archive or a rejection))
  end

  # What has its own module to be decided with.
  defp decision(:access_request), do: AccessDecision
  defp decision(:workflow_version), do: WorkflowDecision
  defp decision(_pointer), do: PointerDecision

  defp require_open(dispute) do
    if dispute.open,
      do: dispute,
      else: Context.fail!(:dispute_closed, "Dispute #{dispute.id} is already resolved")
  end

  defp require_closable(gap) do
    if gap.state not in [:open, :predicted],
      do: Context.fail!(:invalid_transition, "Gap #{gap.id} is #{gap.state}")
  end

  defp blank?(reason), do: String.trim(reason || "") == ""

  # a simulation goes on without it, and its item says that deciding will need one (DE13)
  defp require_reason(cmd) do
    cond do
      not blank?(cmd[:reason]) -> cmd.reason
      simulate?(cmd) -> ""
      true -> Context.fail!(:reason_required, ~s("#{cmd.action}" requires a reason))
    end
  end

  defp authorize(d, ctx, area, action),
    do: Context.authorize(d, ctx.actor, area, Atom.to_string(action))

  # ───────────────────────────── Claims ─────────────────────────────

  defp on_claim(d, ctx, cmd, claim) do
    area = Context.must_area(d, claim.area)
    # undoing takes the permission of the decision it undoes
    authorize(
      d,
      ctx,
      area.id,
      if(cmd.action == :undo, do: Undo.action_of(claim), else: cmd.action)
    )

    claim_action(cmd.action, d, ctx, cmd, claim, area)
  end

  defp claim_action(:approve, d, ctx, cmd, claim, area) do
    if claim.state != :proposed,
      do:
        Context.fail!(
          :invalid_transition,
          "Claim #{claim.id} is #{claim.state}, not proposed"
        )

    root = if claim.kind == :change, do: claim.about
    # a move holds the area the claim leaves as well (request 11)
    extra = if claim.kind == :move, do: [Context.must_claim(d, claim.about).area], else: []
    # before locking (ADR-009)
    [vector] = Context.embed!(d, [claim.text], :document)

    # the links it creates may pass doubt on to claims of other areas
    read = fn ->
      {linked, areas} = Publish.link_scope(d, claim)
      {List.wrap(root) ++ linked, extra ++ areas}
    end

    Cascade.with_lock_reading(
      d,
      area.id,
      read,
      fn tx, locked ->
        fresh = Context.must_claim(d, claim.id, tx)

        {published, report} =
          Publish.publish_candidate(ctx, tx, fresh, area, locked, %{
            vector: vector,
            valid_until: cmd[:valid_until]
          })

        if fresh.origin != :manual,
          do:
            :ok =
              d.guides.add_example(tx, area.id, %{
                kind: :approved,
                claim_text: published.text,
                excerpt: published.source[:excerpt]
              })

        approved(d, ctx.actor, published, report)
      end
    )
  end

  defp claim_action(:undo, d, ctx, cmd, claim, area),
    do: Undo.run(d, ctx, claim, area, require_reason(cmd))

  defp claim_action(:reject, d, ctx, cmd, claim, area) do
    reason = require_reason(cmd)

    Cascade.with_lock(d, area.id, nil, fn tx, _locked ->
      rejected = Context.ok!(Claim.reject(Context.must_claim(d, claim.id, tx)))
      :ok = d.claims.save(tx, rejected)

      ev =
        Context.emit(ctx, tx, "ClaimRejected", "claim:#{claim.id}", area.id, %{
          reason: reason,
          previous: :proposed
        })

      Context.notify(
        ctx,
        tx,
        rejected.author,
        ev,
        "Your proposal #{claim.id} was rejected: #{reason}"
      )

      for gap <- d.gaps.list(tx, %{proposal: claim.id, states: [:proposed]}) do
        :ok = d.gaps.save(tx, %{gap | state: :open, proposal: nil})
        Context.emit(ctx, tx, "GapReopened", "gap:#{gap.id}", gap.area, %{rejected: claim.id})
      end

      if rejected.origin != :manual,
        do:
          :ok =
            d.guides.add_example(tx, area.id, %{
              kind: :rejected,
              claim: rejected.id,
              claim_text: rejected.text,
              excerpt: rejected.source[:excerpt],
              reason: reason
            })

      ["#{claim.id} rejected"]
    end)
  end

  defp claim_action(:renew, d, ctx, cmd, claim, area) do
    Cascade.with_lock(d, area.id, claim.id, fn tx, locked ->
      until =
        cmd[:valid_until] ||
          TtlPolicy.default_valid_until(area.policy, Context.now(d), claim.tags || [])

      renewed = Context.ok!(Claim.renew(Context.must_claim(d, claim.id, tx), until))
      :ok = d.claims.save(tx, renewed)
      Context.emit(ctx, tx, "ClaimRenewed", "claim:#{claim.id}", area.id, %{valid_until: until})

      cleared =
        Cascade.clear_dependents(ctx, tx, claim.id, locked, SuspicionCause.renewal_of(claim.id))

      cleared = seen_claims(d, ctx.actor, cleared)
      ending = if until, do: DateTime.to_iso8601(until), else: "no expiry"

      %{
        effects:
          ["#{claim.id} active until #{ending}"] ++
            Enum.map(cleared, &"#{&1.id} cause removed"),
        reached: cleared
      }
    end)
  end

  defp claim_action(:archive, d, ctx, cmd, claim, area) do
    reason = require_reason(cmd)

    Cascade.with_lock(d, area.id, claim.id, fn tx, locked ->
      fresh = Context.must_claim(d, claim.id, tx)
      archived = Context.ok!(Claim.archive(fresh))
      :ok = d.claims.save(tx, archived)
      Context.unindex_claim(d, tx, claim.id)

      Context.emit(ctx, tx, "ClaimArchived", "claim:#{claim.id}", area.id, %{
        reason: reason,
        previous: fresh.state
      })

      suspect = Cascade.mark_dependents_suspect(ctx, tx, archived, locked, :archive)
      suspect = seen_claims(d, ctx.actor, suspect)

      %{
        effects: ["#{claim.id} archived" | Enum.map(suspect, &"#{&1.id} suspect")],
        reached: suspect
      }
    end)
  end

  defp claim_action(:merge, d, ctx, cmd, claim, area) do
    into = cmd[:merge_into]

    if !into or into == claim.id,
      do: Context.fail!(:merge_target_required, "merge needs a different mergeInto claim")

    # one the decider does not see is answered as a claim that does not exist, before anything is said of
    # it: whatever the kind of the id, since only a claim can be the survivor
    if hidden?(d, ctx.actor, into, :merge), do: not_found!(:claim, into)
    survivor = Context.must_claim(d, into)
    authorize(d, ctx, survivor.area, :merge)

    # repoint reshapes the graph (ADR-017)
    Cascade.with_lock(
      d,
      area.id,
      nil,
      fn tx, _locked -> merge(d, ctx, tx, claim, area, into) end,
      [survivor.area, Context.graph_lock()]
    )
  end

  defp claim_action(action, _d, _ctx, _cmd, _claim, _area),
    do: Context.fail!(:invalid_action, ~s("#{action}" does not apply to a claim))

  defp approved(d, actor, published, report) do
    suspect = seen_claims(d, actor, report.suspect)

    gaps =
      Enum.filter(report.gaps, &(is_nil(&1.area) or Context.can_see_area?(d, actor, &1.area)))

    effects =
      ["#{published.id} active (v#{published.version})"] ++
        Enum.map(suspect, &"#{&1.id} suspect") ++
        Enum.map(gaps, &"#{&1.id} resolved, #{told(&1.told)}")

    %{effects: effects, reached: suspect}
  end

  defp told(1), do: "1 person who asked is told"
  defp told(n), do: "#{n} people who asked are told"

  defp merge(d, ctx, tx, claim, area, into) do
    target = Context.must_claim(d, into, tx)

    if target.state not in [:active, :suspect, :expired],
      do: Context.fail!(:invalid_target, "Cannot merge into a #{target.state} claim")

    merged = Context.ok!(Claim.archive(Context.must_claim(d, claim.id, tx), into))
    refuse_cycle(d, tx, ctx.actor, claim.id, into)
    :ok = d.claims.save(tx, merged)
    Context.unindex_claim(d, tx, claim.id)
    moved = moving_links(d, ctx.actor, claim.id, into)
    :ok = d.graph.repoint(tx, claim.id, into)
    Context.emit(ctx, tx, "ClaimsMerged", "claim:#{claim.id}", area.id, %{into: into})

    Context.emit(ctx, tx, "LinkRepointed", "claim:#{claim.id}", area.id, %{
      from: claim.id,
      to: into
    })

    closed =
      for dup <- d.disputes.find_open_involving(tx, claim.id), dup.type == :duplicate do
        :ok = d.disputes.save(tx, %{dup | open: false})

        ev =
          Context.emit(ctx, tx, "DisputeResolved", "dispute:#{dup.id}", area.id, %{
            outcome: :merged,
            into: into
          })

        for reporter <- dup.reporters,
            do:
              Context.notify(
                ctx,
                tx,
                reporter,
                ev,
                "Duplicate #{claim.id} was merged into #{into}"
              )

        dup
      end

    # a dispute is seen with the claim it is about
    closed =
      for dup <- closed,
          sees_claim?(d, ctx.actor, dup.claim),
          do: "#{dup.id} closed (merged)"

    links = if moved == 1, do: "1 link moved", else: "#{moved} links moved"

    %{effects: ["#{claim.id} merged into #{into}", links | closed], reached: []}
  end

  # How many links of `merged` move to the survivor, asked before they do: not the one between the two,
  # which disappears, nor one the survivor already has, which is dropped, nor those whose other end the
  # actor does not see.
  defp moving_links(d, actor, merged, into) do
    ends =
      for direction <- [:up, :down],
          type <- @link_types,
          step <-
            d.graph.walk(d.scope, merged, %{direction: direction, depth: 1, types: [type]}),
          step.node != into,
          not d.graph.exists?(d.scope, repointed(step.via, merged, into)),
          do: step.node

    hidden =
      for claim <- d.claims.get_many(d.scope, Enum.uniq(ends)),
          not Context.can_see?(d, actor, claim),
          into: MapSet.new(),
          do: claim.id

    Enum.count(ends, &(not MapSet.member?(hidden, &1)))
  end

  # the edge `repoint` makes of a link of `merged`
  defp repointed(%{from: merged, type: type, to: to}, merged, into),
    do: %{from: into, to: to, type: type}

  defp repointed(%{from: from, type: type}, _merged, into),
    do: %{from: from, to: into, type: type}

  # Merging turns both claims into one node, so a `depends_on` path between them
  # through a third claim would become a cycle (invariant 8). A direct link just
  # disappears (ADR-018).
  defp refuse_cycle(d, tx, actor, merged, into) do
    case indirect_path(d, tx, merged, into) || indirect_path(d, tx, into, merged) do
      nil ->
        :ok

      path ->
        names = Enum.map(path, &visible_name(d, tx, actor, &1))

        Context.fail!(
          :cycle,
          "Merging would create a depends_on cycle: #{Enum.join(names, " → ")}"
        )
    end
  end

  defp visible_name(d, tx, actor, id) do
    node = d.claims.get(tx, id)
    if node && !Context.can_see?(d, actor, node), do: "(hidden)", else: id
  end

  # A `depends_on` path from `from` to `to` with at least one claim in between, or nil.
  # Walks from each direct successor: a walk from `from` would hide longer paths
  # behind a direct link.
  defp indirect_path(d, tx, from, to) do
    up = %{direction: :up, types: [:depends_on]}

    d.graph.walk(tx, from, Map.put(up, :depth, 1))
    |> Enum.map(& &1.node)
    |> Enum.reject(&(&1 == to))
    |> Enum.find_value(fn first ->
      reached = d.graph.walk(tx, first, Map.put(up, :depth, 1000))
      previous = Map.new(reached, &{&1.node, &1.via.from})
      if Map.has_key?(previous, to), do: [from | back_to(previous, first, [to])]
    end)
  end

  defp back_to(_previous, first, [first | _] = path), do: path

  defp back_to(previous, first, [node | _] = path),
    do: back_to(previous, first, [previous[node] | path])

  # ──────────────────────────── Disputes ────────────────────────────
  # approve = the claim stands (dispute dismissed); archive = the dispute is upheld
  # and the disputed claim is archived. A contradiction's `against` claim is restored
  # in both cases. A duplicate is upheld with `merge` on the claim, which closes it.
  # A side archived or merged meanwhile stays as it is: only the causes of the dispute leave it.

  defp on_dispute(d, ctx, cmd, dispute) do
    require_open(dispute)
    claim = Context.must_claim(d, dispute.claim)
    area = Context.must_area(d, claim.area)
    authorize(d, ctx, area.id, cmd.action)

    if cmd.action == :archive and dispute.type == :duplicate,
      do: Context.fail!(:invalid_action, "To uphold a duplicate, merge the claims")

    if cmd.action not in [:approve, :archive],
      do:
        Context.fail!(
          :invalid_action,
          ~s["#{cmd.action}" does not apply to a dispute (use approve or archive)]
        )

    other = if dispute.type == :contradiction, do: dispute.against
    roots = if dispute.type == :duplicate, do: [], else: Enum.reject([claim.id, other], &is_nil/1)

    w = %{
      ctx: ctx,
      dispute: dispute,
      claim: claim,
      area: area,
      other: other,
      roots: roots,
      match: SuspicionCause.dispute_of(dispute.id)
    }

    with_survivors(d, w, cmd, 0)
  end

  # What depends on a merged side hangs from its survivor now, so the cascade walks from there too. A merge
  # between this look and the locks may leave one of those areas unlocked: then it starts again.
  defp with_survivors(d, w, cmd, attempt) do
    {survivors, stranded} = heirs(d, d.scope, w)
    sides = [w.dispute.claim, w.dispute.against] |> Enum.reject(&is_nil/1)

    Cascade.with_lock(
      d,
      w.area.id,
      w.roots ++ Enum.map(survivors, & &1.id),
      fn tx, locked -> resolve(cmd.action, d, tx, locked, w, cmd) end,
      Enum.map(Enum.map(sides, &Context.must_claim(d, &1)) ++ survivors ++ stranded, & &1.area)
    )
  rescue
    error in Cascade.ScopeChangedError ->
      if attempt < d.config.max_lock_retries,
        do: with_survivors(d, w, cmd, attempt + 1),
        else: reraise(error, __STACKTRACE__)
  end

  # `{survivors, stranded}`: the claims the merged sides are part of now, following one merge after another,
  # and, when one of them was deleted with its entity (EN22), the claims that keep a cause of the dispute:
  # the links went with it, so no walk reaches what hung from it.
  defp heirs(d, reader, w) do
    {survivors, deleted?} = survivors(d, reader, d.claims.get_many(reader, w.roots), w.roots)
    {survivors, if(deleted?, do: holders(d, reader, w.match), else: [])}
  end

  defp survivors(d, reader, claims, seen) do
    into =
      for %{state: :archived, merged_into: into} <- claims,
          is_binary(into) and into not in seen,
          uniq: true,
          do: into

    if into == [] do
      {[], false}
    else
      found = d.claims.get_many(reader, into)
      {further, deleted?} = survivors(d, reader, found, into ++ seen)
      {found ++ further, deleted? or length(found) < length(into)}
    end
  end

  # Looked for without locking every claim of the network; only those found are read again with `reader`.
  defp holders(d, reader, match) do
    ids =
      for claim <- d.claims.list(d.scope, %{}),
          Enum.any?(claim.suspicion_causes, match),
          do: claim.id

    d.claims.get_many(reader, ids)
  end

  defp resolve(:approve, d, tx, locked, w, cmd) do
    current = still_open(d, tx, w.dispute)
    stand_down(d, tx, locked, w, current, :dismissed, cmd[:reason])
  end

  defp resolve(:archive, d, tx, locked, w, cmd) do
    reason = require_reason(cmd)
    current = still_open(d, tx, w.dispute)
    fresh = Context.must_claim(d, w.claim.id, tx)

    # archived or merged meanwhile: there is nothing to archive and no new cause
    if fresh.state == :archived,
      do: stand_down(d, tx, locked, w, current, :upheld, reason),
      else: uphold(d, tx, locked, w, current, fresh, reason)
  end

  # Closing without archiving: the causes of the dispute leave, and each side still disputed goes back.
  defp stand_down(d, tx, locked, w, current, outcome, reason) do
    # Clear dependents first: a disputed claim may itself depend on the other one.
    cleared = clear_all(d, tx, locked, w)

    restored =
      if(w.dispute.type != :duplicate,
        do: [restore(d, tx, w, w.claim.id, w.dispute.previous_state)],
        else: []
      ) ++ if(w.other, do: [restore_other(d, tx, w)], else: [])

    close(d, tx, w, current, outcome, reason)
    cleared = seen_claims(d, w.ctx.actor, cleared)

    %{
      effects:
        ["#{w.dispute.id} #{outcome}"] ++
          Enum.reject(restored, &is_nil/1) ++ Enum.map(cleared, &"#{&1.id} cause removed"),
      reached: cleared
    }
  end

  defp uphold(d, tx, locked, w, current, fresh, reason) do
    archived = Context.ok!(Claim.archive(fresh))
    :ok = d.claims.save(tx, archived)
    Context.unindex_claim(d, tx, w.claim.id)

    # Saved before the events of the resolution, so that they date the state it left (CH19). One the cascade
    # reaches waits for it, as its state comes from there.
    dependents = Cascade.dependents(d, tx, w.claim.id, locked)
    cascaded? = Enum.any?(dependents, &(&1.id == w.other))
    early = if w.other && not cascaded?, do: restore_other(d, tx, w)
    close(d, tx, w, current, :upheld, reason)

    Context.emit(w.ctx, tx, "ClaimArchived", "claim:#{w.claim.id}", w.area.id, %{
      reason: reason,
      previous: fresh.state,
      dispute: w.dispute.id
    })

    # The dispute cause becomes an archive cause: add first, then remove, so
    # dependents never look clean.
    suspect = Cascade.mark_suspect(w.ctx, tx, archived, dependents, :archive)
    clear_all(d, tx, locked, w)
    suspect = seen_claims(d, w.ctx.actor, suspect)

    restored = if cascaded?, do: restore_other(d, tx, w), else: early

    disputed =
      if sees_claim?(d, w.ctx.actor, w.claim.id), do: "#{w.claim.id} archived"

    %{
      effects:
        Enum.reject(["#{w.dispute.id} upheld", disputed], &is_nil/1) ++
          Enum.map(suspect, &"#{&1.id} suspect") ++ List.wrap(restored),
      reached: suspect
    }
  end

  # The causes of the dispute leave what hangs from each side and from its survivor, and also the survivors,
  # the archived sides themselves and what a deleted survivor left without links. A side still disputed loses
  # its own when it is restored.
  defp clear_all(d, tx, locked, w) do
    {survivors, stranded} = heirs(d, tx, w)
    survivors = Enum.map(survivors, & &1.id)

    below =
      Enum.flat_map(
        w.roots ++ survivors,
        &Cascade.clear_dependents(w.ctx, tx, &1, locked, w.match)
      )

    sides = Enum.filter(w.roots, &(Context.must_claim(d, &1, tx).state == :archived))
    # read again: the walk may have saved some of them
    own =
      d.claims.get_many(tx, Enum.uniq(sides ++ survivors ++ Enum.map(stranded, & &1.id)))

    if Enum.any?(own, &(not MapSet.member?(locked, &1.area))),
      do: raise(Cascade.ScopeChangedError)

    Enum.uniq(below ++ Cascade.clear_claims(w.ctx, tx, own, w.match))
  end

  defp restore_other(d, tx, w),
    do: restore(d, tx, w, w.other, w.dispute.against_previous_state || :active)

  # Taken in the state it is in now: only one still disputed changes.
  defp restore(d, tx, w, id, previous) do
    case Context.must_claim(d, id, tx) do
      %{state: :disputed} = claim ->
        restored =
          claim
          |> Claim.clear_suspicion(w.match)
          |> Claim.resolve_dispute(previous)
          |> Context.ok!()

        :ok = d.claims.save(tx, restored)
        if Context.can_see?(d, w.ctx.actor, restored), do: "#{id} #{restored.state}"

      _archived_or_merged ->
        nil
    end
  end

  # Read again inside the lock: it may have been resolved, or got more evidence (ADR-017).
  defp still_open(d, tx, dispute), do: require_open(d.disputes.get(tx, dispute.id))

  defp close(d, tx, w, current, outcome, reason) do
    :ok = d.disputes.save(tx, %{current | open: false})

    ev =
      Context.emit(w.ctx, tx, "DisputeResolved", "dispute:#{w.dispute.id}", w.area.id, %{
        outcome: outcome,
        reason: reason
      })

    suffix = if reason, do: ": #{reason}", else: ""

    for reporter <- current.reporters,
        do:
          Context.notify(
            w.ctx,
            tx,
            reporter,
            ev,
            "Your dispute #{w.dispute.id} about #{w.claim.id} was #{outcome}#{suffix}"
          )
  end

  # ──────────────────────────── Skill versions ────────────────────────────
  # The same door as a claim: the area's policy decides who may, one transaction under the area lock.

  defp on_skill_version(d, ctx, cmd, id) do
    version = d.skills.get_version(d.scope, id) || not_found!(:skill_version, id)
    authorize(d, ctx, version.area, cmd.action)
    skill_version_action(cmd.action, d, ctx, cmd, version)
  end

  # The owner chooses the channel (stable by default) and may define level and audience (SK13, SK19). Once the
  # approval is committed, and outside its locks, who carries an older version is told (SK18): a handoff that
  # fails never undoes the approval, the effects say which.
  defp skill_version_action(:approve, d, ctx, cmd, version) do
    channel = SkillSupport.channel!(cmd[:channel])
    definition = SkillSupport.definition!(d, cmd)
    deadline = deadline!(d, version, definition, cmd[:deadline])

    effects =
      d.uow.in_area(d.scope, version.area, fn tx ->
        current = d.skills.get_version(tx, version.id)
        if Skill.archived?(d.skills.get(tx, version.skill_id)), do: archived!(d, version)

        approved =
          Context.ok!(
            SkillVersion.approve(current, ctx.actor.id, Context.now(d), channel, deadline)
          )

        :ok = d.skills.save_version(tx, approved)
        define_skill(d, tx, approved, definition)

        ev =
          emit_skill(
            d,
            ctx,
            tx,
            "SkillVersionApproved",
            approved,
            Context.compact(%{channel: channel, deadline: deadline})
          )

        Context.notify(
          ctx,
          tx,
          approved.publisher,
          ev,
          "Your skill version #{skill_name(d, tx, approved)} #{approved.version} was approved"
        )

        [
          "#{approved.id} approved (#{skill_name(d, tx, approved)} #{approved.version}, #{channel})"
        ]
      end)

    effects ++ rollout_effects(d, ctx, version.id)
  end

  defp skill_version_action(:reject, d, ctx, cmd, version) do
    reason = require_reason(cmd)

    d.uow.in_area(d.scope, version.area, fn tx ->
      current = d.skills.get_version(tx, version.id)
      rejected = Context.ok!(SkillVersion.reject(current, ctx.actor.id, Context.now(d), reason))
      :ok = d.skills.save_version(tx, rejected)
      ev = emit_skill(d, ctx, tx, "SkillVersionRejected", rejected, %{reason: reason})

      Context.notify(
        ctx,
        tx,
        rejected.publisher,
        ev,
        "Your skill version #{skill_name(d, tx, rejected)} #{rejected.version} was rejected: #{reason}"
      )

      ["#{rejected.id} rejected (#{skill_name(d, tx, rejected)} #{rejected.version})"]
    end)
  end

  defp skill_version_action(action, _d, _ctx, _cmd, _version),
    do:
      Context.fail!(
        :invalid_action,
        ~s["#{action}" does not apply to a skill version (use approve or reject)]
      )

  # SK27: only a required skill (as it will be once this approval defines it) takes a deadline
  defp deadline!(_d, _version, _definition, nil), do: nil

  defp deadline!(d, version, definition, given) do
    level = definition[:level] || d.skills.get(d.scope, version.skill_id).level
    today = d |> Context.now() |> DateTime.to_date()
    Context.ok!(SkillVersion.deadline(given, level, today))
  end

  defp archived!(d, version), do: SkillSupport.archived!(d.skills.get(d.scope, version.skill_id))

  defp define_skill(_d, _tx, _version, definition) when definition == %{}, do: :ok

  defp define_skill(d, tx, version, definition) do
    skill = Context.ok!(Skill.define(d.skills.get(tx, version.skill_id), definition))
    :ok = d.skills.save(tx, skill)
  end

  # The approval is already committed: whatever the rollout raises is listed, never turned into an error that
  # would be stored as the answer of the approval. The update handoffs go out as the network (SK32), with no
  # limit; one that fails (a recipient who no longer sees the area) is not retried by itself; running `Rollout.run/4` again is safe, the requestIds stop duplicates.
  defp rollout_effects(d, ctx, version_id) do
    do_rollout_effects(Rollout.run(d, ctx.actor.id, version_id, caller(d)))
  rescue
    e -> ["Update handoffs were not sent: #{Exception.message(e)}"]
  end

  defp do_rollout_effects(results) do
    sent = Enum.count(results, &(&1.status == :sent))

    failed =
      for %{status: {:failed, code}} = r <- results,
          do: "Handoff to #{r.to} (agent #{r.agent}) was not sent: #{code}"

    if(sent > 0, do: ["#{sent} update handoffs sent to agents on an older version"], else: []) ++
      failed
  end

  # the key the approval came through, for the handoffs it sends
  defp caller(d) do
    via = Context.provenance(d)
    Map.reject(%{key: via[:via], key_id: via[:via_id]}, fn {_k, v} -> is_nil(v) end)
  end

  defp emit_skill(d, ctx, tx, type, version, extra) do
    Context.emit(
      ctx,
      tx,
      type,
      "skill:#{version.skill_id}",
      version.area,
      Map.merge(
        %{skill: skill_name(d, tx, version), version: version.version, version_id: version.id},
        extra
      )
    )
  end

  defp skill_name(d, tx, version), do: d.skills.get(tx, version.skill_id).name

  # ────────────────────────────── Gaps ──────────────────────────────

  defp on_gap(d, ctx, cmd, gap) do
    if cmd.action != :close_gap,
      do: Context.fail!(:invalid_action, ~s("#{cmd.action}" does not apply to a gap))

    # A gap with no area has no owner: assigning comes first (ADR-037). A predicted one
    # is a suggestion built from anonymous searches, so any owner may dismiss it, and
    # the lock is the unassigned one it was created with (ADR-038).
    lock = close_lock(d, ctx, gap)

    close_reason =
      cmd[:close_reason] || Context.fail!(:reason_required, "close_gap requires closeReason")

    require_closable(gap)
    if close_reason == :live_data, do: require_pointer(d, ctx.actor, cmd[:pointer])

    # Closing as duplicate leaves memory: the canonical gap this one restates (ADR-036).
    canonical = if close_reason == :duplicate, do: SimilarGaps.find_canonical(d, gap, ctx.actor)

    d.uow.in_area(d.scope, lock, fn tx ->
      # Read again inside the lock: requesters or a proposal may have arrived meanwhile (ADR-017).
      current = d.gaps.get(tx, gap.id)
      require_closable(current)

      :ok =
        d.gaps.save(tx, %{
          current
          | state: :closed,
            close_reason: close_reason,
            proposal: cmd[:pointer],
            canonical_gap_id: canonical && canonical.id,
            closed_at: Context.now(d)
        })

      ev =
        Context.emit(ctx, tx, "GapClosed", "gap:#{gap.id}", gap.area, %{
          reason: close_reason,
          pointer: cmd[:pointer]
        })

      for requester <- current.requesters,
          do:
            Context.notify(
              ctx,
              tx,
              requester,
              ev,
              ~s(Your question "#{current.question}" was closed: #{close_reason})
            )

      ["#{gap.id} closed (#{close_reason})"]
    end)
  end

  # DE7, PT24: a pointer the actor sees and that is active, or (until they are migrated) an old pointer claim.
  defp require_pointer(d, actor, "pointer_" <> _ = id) do
    with %Pointer{state: :active} = pointer <- d.pointers.get(d.scope, id),
         true <- PointerSupport.visible?(d, actor, pointer, d.scope),
         # a broken pointer is no way to the data (PT31)
         false <- PointerSupport.health(d, pointer) == :broken do
      :ok
    else
      _ -> pointer_required!()
    end
  end

  defp require_pointer(d, actor, pointer_id) do
    pointer = if pointer_id, do: d.claims.get(d.scope, pointer_id)

    if !pointer or pointer.type != :pointer or pointer.state != :active or
         not Context.can_see?(d, actor, pointer),
       do: pointer_required!()
  end

  defp pointer_required! do
    Context.fail!(
      :pointer_required,
      ~s|closeReason "live_data" requires an active pointer that is not broken: the id of one (pointer_…, see the pointer tool)|
    )
  end

  # The area a gap's closure locks, authorizing first: an assigned gap needs its owner
  # (ADR-037); an unassigned prediction is dismissed by an owner of any area, because it
  # belongs to no one yet and it is a suggestion, not knowledge (ADR-038).
  defp close_lock(d, ctx, %{area: area}) when is_binary(area) do
    authorize(d, ctx, area, :close_gap)
    area
  end

  defp close_lock(d, ctx, gap) do
    if gap.kind == :predicted and decides_anywhere?(d, ctx.actor),
      do: SimilarGaps.unassigned(),
      else: Context.fail!(:gap_unassigned, "Gap #{gap.id} has no area yet")
  end

  defp decides_anywhere?(d, actor) do
    Enum.any?(
      d.areas.tree(d.scope, nil),
      &d.access.can_decide?(d.scope, actor, &1.id, "close_gap")
    )
  end
end

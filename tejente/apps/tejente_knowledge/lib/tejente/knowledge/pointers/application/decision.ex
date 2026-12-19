defmodule Tejente.Knowledge.Pointers.Application.Decision do
  @moduledoc """
  What `decide` does with a pointer (`pointer_…`, PT2) and with a proposal to change its instructions (`ptrr_…`,
  PT4, PT13), with the policy of the area like a claim: `approve` or `reject` (a reason is required), one by one.

  Approving a pointer makes it `active` and its first revision `approved`; rejecting leaves both `rejected` with the
  reason. The first revision is not decided apart from its pointer. Approving a later revision makes it the one that
  rules; rejecting it leaves the one that ruled. Nothing is found by whoever does not see the area and the
  destination of the pointer (`not_found`); who sees it and may not decide is refused.

  `run(deps, ctx, cmd, id)` returns the effects, as `decide` lists them.
  """
  alias Tejente.Knowledge.Pointers.Application.{Indexing, Support}
  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, TargetKind}

  @spec run(Deps.t(), Context.t(), map(), String.t()) :: [String.t()]
  def run(%Deps{} = d, ctx, cmd, id) do
    case TargetKind.kind_of(id) do
      :pointer -> on_pointer(d, ctx, cmd, id)
      :pointer_revision -> on_revision(d, ctx, cmd, id)
    end
  end

  # ── a pointer ──────────────────────────────────────────────────────────────────────────────

  defp on_pointer(d, ctx, cmd, id) do
    pointer = Support.visible!(d, ctx.actor, id, d.scope)
    authorize(d, ctx, pointer.area, cmd.action)
    pointer_action(cmd.action, d, ctx, cmd, pointer)
  end

  defp pointer_action(:approve, d, ctx, _cmd, pointer) do
    effects = approve_pointer(d, ctx, pointer)
    # outside the transaction: an embedding is an external call
    Indexing.refresh(d, pointer.id)
    effects
  end

  defp pointer_action(:reject, d, ctx, cmd, pointer) do
    reason = require_reason(cmd)

    d.uow.in_area(d.scope, pointer.area, fn tx ->
      current = Support.visible!(d, ctx.actor, pointer.id, tx)
      at = Context.now(d)
      first = first_revision!(d, tx, current)
      rejected = Context.ok!(Pointer.reject(current, ctx.actor.id, at, reason))
      revision = Context.ok!(PointerRevision.reject(first, ctx.actor.id, at, reason))
      :ok = d.pointers.save(tx, rejected)
      :ok = d.pointers.save_revision(tx, revision)

      ev =
        emit(ctx, tx, "PointerRejected", rejected, %{revision_id: revision.id, reason: reason})

      Context.notify(
        ctx,
        tx,
        rejected.proposer,
        ev,
        "Your pointer #{rejected.name} (#{rejected.id}) was rejected: #{reason}"
      )

      ["#{rejected.id} rejected (#{rejected.name})"]
    end)
  end

  defp pointer_action(action, _d, _ctx, _cmd, _pointer), do: not_applicable(action, "a pointer")

  defp approve_pointer(d, ctx, pointer) do
    d.uow.in_area(d.scope, pointer.area, fn tx ->
      current = Support.visible!(d, ctx.actor, pointer.id, tx)
      at = Context.now(d)
      first = first_revision!(d, tx, current)
      approved = Context.ok!(Pointer.approve(current, ctx.actor.id, at))
      revision = Context.ok!(PointerRevision.approve(first, ctx.actor.id, at))
      :ok = d.pointers.save(tx, approved)
      :ok = d.pointers.save_revision(tx, revision)

      ev =
        emit(ctx, tx, "PointerApproved", approved, %{revision_id: revision.id})

      Context.notify(
        ctx,
        tx,
        approved.proposer,
        ev,
        "Your pointer #{approved.name} (#{approved.id}) was approved"
      )

      ["#{approved.id} approved (#{approved.name})"]
    end)
  end

  # A pointer that is proposed has exactly one revision: the first one, pending. Anything else is a transition
  # the aggregate refuses by saying the state the pointer is in.
  defp first_revision!(d, tx, %Pointer{state: :proposed} = pointer) do
    d.pointers.revisions(tx, pointer.id) |> PointerRevision.pending() ||
      Context.fail!(:invalid_transition, "Pointer #{pointer.id} has no first revision to decide")
  end

  defp first_revision!(_d, _tx, %Pointer{} = pointer),
    do:
      Context.fail!(
        :invalid_transition,
        "Pointer #{pointer.id} is #{pointer.state}, not proposed"
      )

  # ── a proposal to change the instructions ─────────────────────────────────────────────────

  defp on_revision(d, ctx, cmd, id) do
    revision = d.pointers.get_revision(d.scope, id) || not_found!(id)
    pointer = Support.visible!(d, ctx.actor, revision.pointer_id, d.scope)

    if not Support.revision_reviewer?(d, ctx.actor, revision), do: not_found!(id)

    authorize(d, ctx, pointer.area, cmd.action)
    first?(pointer, revision)
    revision_action(cmd.action, d, ctx, cmd, revision)
  end

  # The first instructions travel with the pointer: it is the pointer that is approved or rejected.
  defp first?(%Pointer{state: :proposed} = pointer, revision) do
    Context.fail!(
      :invalid_transition,
      "Revision #{revision.id} is the first instructions of pointer #{pointer.id}, which is still proposed: " <>
        "decide the pointer (#{pointer.id}), which decides them with it"
    )
  end

  defp first?(_pointer, _revision), do: :ok

  defp revision_action(:approve, d, ctx, _cmd, revision) do
    d.uow.in_area(d.scope, revision.area, fn tx ->
      {pointer, current} = fresh!(d, ctx, tx, revision)
      approved = Context.ok!(PointerRevision.approve(current, ctx.actor.id, Context.now(d)))
      :ok = d.pointers.save_revision(tx, approved)

      :ok =
        d.pointers.save(
          tx,
          Pointer.record(pointer, :revision_approved, %{revision_id: approved.id}, stamp(d, ctx))
        )

      ev = emit(ctx, tx, "PointerApproved", pointer, %{revision_id: approved.id})

      Context.notify(
        ctx,
        tx,
        approved.author,
        ev,
        "Your change of instructions #{approved.id} of pointer #{pointer.name} was approved"
      )

      ["#{approved.id} approved (new instructions of #{pointer.id})"]
    end)
  end

  defp revision_action(:reject, d, ctx, cmd, revision) do
    reason = require_reason(cmd)

    d.uow.in_area(d.scope, revision.area, fn tx ->
      {pointer, current} = fresh!(d, ctx, tx, revision)

      rejected =
        Context.ok!(PointerRevision.reject(current, ctx.actor.id, Context.now(d), reason))

      :ok = d.pointers.save_revision(tx, rejected)

      :ok =
        d.pointers.save(
          tx,
          Pointer.record(
            pointer,
            :revision_rejected,
            %{revision_id: rejected.id},
            Map.put(stamp(d, ctx), :reason, reason)
          )
        )

      ev =
        emit(ctx, tx, "PointerRejected", pointer, %{revision_id: rejected.id, reason: reason})

      Context.notify(
        ctx,
        tx,
        rejected.author,
        ev,
        "Your change of instructions #{rejected.id} of pointer #{pointer.name} was rejected: #{reason}"
      )

      ["#{rejected.id} rejected (instructions of #{pointer.id} stay)"]
    end)
  end

  defp revision_action(action, _d, _ctx, _cmd, _revision),
    do: not_applicable(action, "a change of instructions")

  # Read again under the lock: the pointer must still be open and the revision still pending.
  defp fresh!(d, ctx, tx, revision) do
    pointer = Support.visible!(d, ctx.actor, revision.pointer_id, tx)

    if pointer.state != :active,
      do:
        Context.fail!(
          :invalid_transition,
          "Pointer #{pointer.id} is #{pointer.state}: its instructions are no longer decided"
        )

    {pointer, d.pointers.get_revision(tx, revision.id)}
  end

  # ── shared ─────────────────────────────────────────────────────────────────────────────────

  defp stamp(d, ctx), do: %{by: ctx.actor.id, at: Context.now(d)}

  defp emit(ctx, tx, type, pointer, data),
    do: Context.emit(ctx, tx, type, "pointer:#{pointer.id}", pointer.area, data)

  defp authorize(d, ctx, area, action),
    do: Context.authorize(d, ctx.actor, area, Atom.to_string(action))

  defp require_reason(cmd) do
    if String.trim(cmd[:reason] || "") == "",
      do: Context.fail!(:reason_required, ~s("#{cmd.action}" requires a reason)),
      else: cmd.reason
  end

  defp not_found!(id), do: Context.fail!(:not_found, "Pointer #{id} not found")

  defp not_applicable(action, what),
    do:
      raise(
        DomainError.new(
          :invalid_action,
          ~s["#{action}" does not apply to #{what} (use approve or reject)]
        )
      )
end

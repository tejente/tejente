defmodule Tejente.Knowledge.Disputes.Application.Dispute do
  @moduledoc """
  dispute: flag that a claim is doubtful, contradicts another or duplicates
  another, even without the correction (ADR-006).
  Resolution happens through `decide`.

  `cmd` (snake_case): `request_id`, `id` (the claim),
  `type` (`:contradiction | :doubtful | :duplicate`), `against` (required for
  contradiction and duplicate) and `reason`.

  Returns `{:ok, %{dispute_id, is_new, state, notified, escalates_at}}` (`is_new`
  is false when the report was added as evidence to an open dispute), or
  `{:error, %DomainError{}}`.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Disputes.Domain.Dispute, as: DisputeRecord
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, IsoDuration, WritePolicy}

  @disputable [:active, :suspect, :expired]
  @types [:contradiction, :doubtful, :duplicate]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> dispute(d, actor_id, cmd) end)

  @doc "When a dispute opened `at` in an area with this policy escalates if nobody decides."
  @spec escalates_at(map(), DateTime.t()) :: DateTime.t()
  def escalates_at(policy, at),
    do: IsoDuration.add(at, IsoDuration.new!(WritePolicy.escalation_deadline(policy)))

  defp dispute(d, actor_id, cmd) do
    key = Context.idempotency_key("dispute", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> dispute_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp dispute_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {claim, against} = validate(d, actor, cmd)
    area = Context.must_area(d, claim.area)

    escalates_at = escalates_at(area.policy, Context.now(d))

    ctx = Context.new(d, actor)

    # duplicate: no state change and no cascade (a duplicate is not false).
    roots =
      case cmd.type do
        :doubtful -> [claim.id]
        :contradiction -> [claim.id, against.id]
        :duplicate -> []
      end

    w = %{ctx: ctx, cmd: cmd, key: key, claim: claim, against: against, area: area}

    Cascade.with_lock(
      d,
      area.id,
      roots,
      fn tx, locked ->
        # One open dispute per claim: later reports become evidence.
        case d.disputes.find_open_involving(tx, claim.id) do
          [open | _] -> add_evidence(d, tx, w, open)
          [] -> open_new(d, tx, locked, w, escalates_at)
        end
      end,
      if(against, do: [against.area], else: [])
    )
  end

  defp add_evidence(d, tx, w, open) do
    %{ctx: ctx, cmd: cmd, claim: claim} = w
    vs = if cmd[:against], do: " vs #{cmd.against}", else: ""

    reporters =
      if ctx.actor.id in open.reporters,
        do: open.reporters,
        else: open.reporters ++ [ctx.actor.id]

    :ok =
      d.disputes.save(tx, %{
        open
        | reasons: open.reasons ++ ["[#{cmd.type}#{vs}] #{cmd.reason}"],
          reporters: reporters
      })

    ev =
      Context.emit(ctx, tx, "DisputeEvidenceAdded", "dispute:#{open.id}", w.area.id, %{
        type: cmd.type,
        reason: cmd.reason
      })

    Context.notify(
      ctx,
      tx,
      claim.owner,
      ev,
      "New evidence on dispute #{open.id} about #{claim.id}"
    )

    res = %{
      dispute_id: open.id,
      is_new: false,
      state: Context.must_claim(d, claim.id, tx).state,
      notified: [claim.owner],
      escalates_at: open.escalates_at
    }

    :ok = d.idempotency.save(tx, w.key, res)
    res
  end

  defp open_new(d, tx, locked, w, escalates_at) do
    %{ctx: ctx, cmd: cmd, claim: claim, against: against} = w
    id = Context.next_id(d, "dispute")
    fresh = Context.must_claim(d, claim.id, tx)

    state =
      if cmd.type != :duplicate,
        do: open_on(d, tx, locked, ctx, fresh, id).state,
        else: fresh.state

    against_previous_state =
      if cmd.type == :contradiction do
        other = Context.must_claim(d, against.id, tx)
        open_on(d, tx, locked, ctx, other, id)
        other.state
      end

    :ok =
      d.disputes.save(tx, %DisputeRecord{
        id: id,
        claim: claim.id,
        against: against && against.id,
        type: cmd.type,
        reasons: [cmd.reason],
        reporters: [ctx.actor.id],
        previous_state: fresh.state,
        against_previous_state: against_previous_state,
        escalates_at: escalates_at,
        escalation_level: 0,
        open: true
      })

    ev =
      Context.emit(
        ctx,
        tx,
        "DisputeOpened",
        "dispute:#{id}",
        w.area.id,
        Context.with_via(ctx.deps, %{
          claim: claim.id,
          against: against && against.id,
          type: cmd.type
        })
      )

    notified = Enum.uniq([claim.owner | if(against, do: [against.owner], else: [])])
    summary = summary(cmd, claim, against, escalates_at)
    for owner <- notified, do: Context.notify(ctx, tx, owner, ev, summary)

    res = %{
      dispute_id: id,
      is_new: true,
      state: state,
      notified: notified,
      escalates_at: escalates_at
    }

    :ok = d.idempotency.save(tx, w.key, res)
    res
  end

  defp open_on(d, tx, locked, ctx, claim, dispute_id) do
    disputed = Context.ok!(Claim.open_dispute(claim))
    :ok = d.claims.save(tx, disputed)
    Cascade.mark_dependents_suspect(ctx, tx, disputed, locked, :dispute, dispute_id)
    disputed
  end

  defp summary(%{type: :duplicate}, claim, against, _escalates_at),
    do:
      ~s(Possible duplicate: #{claim.id} and #{against.id}. To merge, decide "merge" with mergeInto.)

  defp summary(cmd, claim, _against, escalates_at),
    do:
      "#{claim.id} is disputed (#{cmd.type}): #{cmd.reason}. Escalates on #{Date.to_iso8601(DateTime.to_date(escalates_at))}."

  defp visible_claim(d, actor, id) do
    claim = d.claims.get(d.scope, id)

    if claim && Context.can_see?(d, actor, claim),
      do: claim,
      else: Context.fail!(:not_found, "Claim #{id} not found")
  end

  defp validate(d, actor, cmd) do
    if cmd[:type] not in @types,
      do: Context.fail!(:invalid_type, "Unknown dispute type: #{cmd[:type]}")

    if String.trim(cmd[:reason] || "") == "",
      do: Context.fail!(:reason_required, "A dispute needs a reason")

    claim = visible_claim(d, actor, cmd.id)

    # A claim already disputed is accepted here: the report becomes evidence.
    if claim.state not in [:disputed | @disputable],
      do:
        Context.fail!(
          :invalid_target,
          "Cannot dispute a #{claim.state} claim (reject proposals with decide)"
        )

    {claim, validate_against(d, actor, cmd)}
  end

  defp validate_against(_d, _actor, %{type: :doubtful} = cmd) do
    if cmd[:against],
      do: Context.fail!(:against_not_allowed, ~s(A "doubtful" dispute does not take "against"))
  end

  defp validate_against(d, actor, cmd) do
    cond do
      !cmd[:against] ->
        Context.fail!(:against_required, ~s(A "#{cmd.type}" dispute needs "against"))

      cmd.against == cmd.id ->
        Context.fail!(:invalid_against, "A claim cannot be disputed against itself")

      true ->
        against = visible_claim(d, actor, cmd.against)

        if against.state not in @disputable,
          do:
            Context.fail!(
              :invalid_target,
              ~s(Cannot use a #{against.state} claim as "against")
            )

        against
    end
  end
end

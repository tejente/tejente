defmodule Tejente.Knowledge.Claims.Application.MoveClaim do
  @moduledoc """
  move_claim (request 11, MV1–MV3): a claim changes house, keeping its id, text, source, links,
  subscriptions and history; only its area, its owner and its version change.

  `cmd`: `request_id`, `id` (the claim), `area` (the destination) and `reason`.

  A destination of write level `open` applies the move at once (`status: :moved`). A `reviewed` or
  `protected` one queues a move proposal for its owner (`status: :queued`, with `proposal_id`), who
  approves or rejects it with `decide` like any proposal; approving applies the move, rejecting
  leaves the claim where it is. A claim that does not exist or the actor cannot see is `not_found`
  and a destination the actor cannot see is `area_not_found`: neither says whether it exists.
  Leaving a protected area is for its owner only. Only a standing claim (`active`, `suspect` or
  `expired`) moves, and not to the area it is in.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Deps, Publish}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> move(d, actor_id, cmd) end)

  defp move(d, actor_id, cmd) do
    key = Context.idempotency_key("move_claim", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> move_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp move_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    claim = visible_claim!(d, actor, cmd[:id])
    reason = String.trim(cmd[:reason] || "")
    if reason == "", do: Context.fail!(:reason_required, "A move needs a reason")

    if !cmd[:area] or !Context.can_see_area?(d, actor, cmd.area),
      do: Context.fail!(:area_not_found, "Area #{cmd[:area]} not found")

    target = Context.must_area(d, cmd.area)
    source = Context.must_area(d, claim.area)
    :ok = Context.writable_area!(d, target)
    :ok = Context.writable_area!(d, source)
    check!(d, actor, claim, source, target)
    # a move proposes in the destination and takes the claim out of the source
    :ok = Context.require_level!(d, actor, target.id, :propose)
    :ok = Context.require_level!(d, actor, source.id, :propose)

    ctx = Context.new(d, actor)
    candidate = candidate(d, actor, claim, target, reason)

    publish_now =
      target.policy.level == :open and
        Enum.all?([target.id, source.id], &Context.level?(d, actor, &1, :write))

    Cascade.with_lock(
      d,
      target.id,
      nil,
      fn tx, locked ->
        # the claim may have moved or changed state while the areas were being locked
        fresh = Context.must_claim(d, claim.id, tx)

        if fresh.area != source.id or fresh.state not in [:active, :suspect, :expired],
          do: Context.fail!(:invalid_transition, "Claim #{claim.id} changed meanwhile: ask again")

        :ok = d.claims.save(tx, candidate)

        result =
          if publish_now,
            do: apply_now(ctx, tx, candidate, target, locked, reason, source),
            else: queue(ctx, tx, candidate, target, source)

        :ok = d.idempotency.save(tx, key, result)
        result
      end,
      [source.id]
    )
  end

  # Invisible claims do not exist (ADR-025).
  defp visible_claim!(d, actor, id) do
    claim = id && d.claims.get(d.scope, id)

    if !claim or claim.kind != :claim or !Context.can_see?(d, actor, claim),
      do: Context.fail!(:not_found, "Claim #{id} not found"),
      else: claim
  end

  defp check!(d, actor, claim, source, target) do
    cond do
      claim.area == target.id ->
        Context.fail!(:invalid_input, "Claim #{claim.id} is already in area #{target.id}")

      claim.state not in [:active, :suspect, :expired] ->
        Context.fail!(
          :invalid_transition,
          ~s(Cannot move claim #{claim.id} in state "#{claim.state}")
        )

      # Leaving a protected area is not something any reader may start.
      source.policy.level == :protected ->
        :ok = Context.authorize(d, actor, source.id, "approve")

      true ->
        :ok
    end
  end

  # The candidate is the proposal a destination's owner reviews: the same text, from the claim it
  # is about, in the destination; the reason travels as the excerpt of its source.
  defp candidate(d, actor, claim, target, reason) do
    %Claim{
      id: Context.next_id(d, "claim"),
      version: 1,
      text: claim.text,
      type: claim.type,
      kind: :move,
      about: claim.id,
      area: target.id,
      scope: claim.scope,
      tags: claim.tags,
      owner: target.owner,
      source: %{location: claim.source.location, excerpt: "Move requested: " <> reason},
      valid_from: Context.now(d),
      state: :proposed,
      suspicion_causes: [],
      visibility: claim.visibility,
      author: actor.id,
      origin: :manual
    }
  end

  defp apply_now(ctx, tx, candidate, target, locked, reason, source) do
    {moved, _report} =
      Publish.publish_candidate(ctx, tx, candidate, target, locked, %{reason: reason})

    %{status: :moved, claim_id: moved.id, from: source.id, to: target.id, version: moved.version}
  end

  defp queue(ctx, tx, candidate, target, source) do
    ev =
      Context.emit(
        ctx,
        tx,
        "ProposalCreated",
        "claim:#{candidate.id}",
        target.id,
        Context.with_via(ctx.deps, %{
          type: :move,
          about: candidate.about,
          from: source.id
        })
      )

    Context.notify(
      ctx,
      tx,
      target.owner,
      ev,
      "New move proposal to review in #{target.id}: #{candidate.about} from #{source.id}"
    )

    %{
      status: :queued,
      claim_id: candidate.about,
      proposal_id: candidate.id,
      from: source.id,
      to: target.id,
      queued_for: target.owner
    }
  end
end

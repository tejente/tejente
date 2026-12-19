defmodule Tejente.Knowledge.AccessRequests.Application.Decision do
  @moduledoc """
  AR4: the decision of an access request, what `decide` runs for an `areq_` id. `approve` (with an optional
  `valid_until`; without it the end asked rules) creates the grant; `reject` needs a reason. Who asked never
  decides it, and is told by handoff either way. Answers the effects.
  """
  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Shared.Application.Context

  def run(d, ctx, cmd, id) do
    request = Support.mine!(d, ctx.actor, id, d.scope)

    if request.requester == ctx.actor.id,
      do: Context.fail!(:forbidden, "You cannot decide your own access request")

    if cmd.action not in [:approve, :reject],
      do:
        Context.fail!(
          :invalid_action,
          ~s["#{cmd.action}" does not apply to an access request (use approve or reject)]
        )

    Context.authorize(d, ctx.actor, request.area, Atom.to_string(cmd.action))
    area = Context.must_area(d, request.area)
    if cmd.action == :approve, do: :ok = Context.writable_area!(d, area)

    d.uow.in_area(d.scope, request.area, fn tx ->
      apply_decision(cmd.action, d, ctx, tx, d.access_requests.get_request(tx, id), cmd)
    end)
  end

  defp apply_decision(:approve, d, ctx, tx, request, cmd) do
    now = Context.now(d)
    until = cmd[:valid_until] || request.until
    grant_id = Context.next_id(d, "agrant")

    approved =
      Context.ok!(AccessRequest.approve(request, ctx.actor.id, now, until, grant_id))

    grant = %AccessGrant{
      id: grant_id,
      area: request.area,
      beneficiary: request.requester,
      level: request.level,
      until: until,
      granted_by: ctx.actor.id,
      granted_at: now,
      reason: request.reason,
      request: request.id
    }

    :ok = d.access_requests.save_grant(tx, grant)
    :ok = d.access_requests.save_request(tx, approved)
    Support.emit(ctx, tx, "AccessGranted", approved, %{grant: grant.id})
    ending = if until, do: "until #{DateTime.to_iso8601(until)}", else: "with no end"

    Support.tell(
      ctx,
      tx,
      approved,
      "Your access request #{request.id} to #{request.area} was approved: level " <>
        "#{request.level}, #{ending}"
    )

    ["#{request.id} approved (#{grant.id}, #{request.level} on #{request.area}, #{ending})"]
  end

  defp apply_decision(:reject, d, ctx, tx, request, cmd) do
    reason = String.trim(cmd[:reason] || "")

    if reason == "",
      do: Context.fail!(:reason_required, ~s("reject" requires a reason))

    rejected = Context.ok!(AccessRequest.reject(request, ctx.actor.id, Context.now(d), reason))
    :ok = d.access_requests.save_request(tx, rejected)
    Support.emit(ctx, tx, "AccessRejected", rejected)

    Support.tell(
      ctx,
      tx,
      rejected,
      "Your access request #{request.id} to #{request.area} was rejected: #{reason}"
    )

    ["#{request.id} rejected"]
  end
end

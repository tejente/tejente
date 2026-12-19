defmodule Tejente.Knowledge.AccessRequests.Application.Support do
  @moduledoc false
  # Shared by the use cases of access requests: who sees one, how it reads, its events and the handoff
  # that tells who asked.
  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @handoff_days 14

  @doc "Whether the actor decides in the area: the owner, a `decide` cell or a delegation."
  def decides?(%Deps{} = d, actor, area, action \\ "approve"),
    do: d.access.can_decide?(d.scope, actor, area, action)

  @doc "The request, for who asked and for who decides in its area; to anybody else it does not exist."
  def mine!(%Deps{} = d, actor, id, reader) do
    with "areq_" <> _ <- id,
         %AccessRequest{} = request <- d.access_requests.get_request(reader, id),
         true <- request.requester == actor.id or decides?(d, actor, request.area) do
      request
    else
      _ -> not_found!(id)
    end
  end

  def not_found!(id), do: Context.fail!(:not_found, "Access request #{id} not found")

  def grant_of(%Deps{}, %AccessRequest{grant_id: nil}, _reader), do: nil

  def grant_of(%Deps{} = d, %AccessRequest{grant_id: id}, reader),
    do: d.access_requests.get_grant(reader, id)

  @doc """
  The request as it is answered. An approved request whose grant ended reads `expired` at once, by the
  clock, whether or not the periodic process closed it yet.
  """
  def view(%Deps{} = d, %AccessRequest{} = r, opts \\ []) do
    now = Context.now(d)
    grant = grant_of(d, r, d.scope)
    ended? = grant != nil and AccessGrant.ended?(grant, now)

    base =
      Context.compact(%{
        id: r.id,
        area: r.area,
        requester: r.requester,
        agent: r.agent && r.agent.name,
        reason: r.reason,
        level: r.level,
        until: r.until,
        state: if(ended?, do: :expired, else: r.state),
        requested_at: r.created_at,
        decided_by: r.decided_by,
        decided_at: r.decided_at,
        decision_reason: r.decision_reason,
        grant: grant && grant_view(grant, now)
      })

    if opts[:history],
      do: Map.put(base, :history, history(r, grant, ended?)),
      else: base
  end

  defp grant_view(%AccessGrant{} = g, now),
    do:
      Context.compact(%{
        id: g.id,
        area: g.area,
        level: g.level,
        until: g.until,
        current: AccessGrant.current?(g, now),
        state: if(AccessGrant.ended?(g, now), do: :expired, else: g.state),
        granted_by: g.granted_by,
        granted_at: g.granted_at,
        closed_by: g.closed_by,
        closed_at: g.closed_at,
        close_reason: g.close_reason
      })

  # The end already reached and not yet recorded is told all the same: it happened at `until`.
  defp history(r, grant, true), do: r.history ++ [%{action: :expired, at: grant.until}]
  defp history(r, _grant, false), do: r.history

  @doc "An event of the request: ids only, never its reason."
  def emit(ctx, tx, type, %AccessRequest{} = r, extra \\ %{}),
    do:
      Context.emit(
        ctx,
        tx,
        type,
        "access:#{r.id}",
        r.area,
        Map.put(extra, :request, r.id)
      )

  @doc """
  Tells who asked, with a handoff anchored to the request, written in the transaction of what it tells: the
  sender is who decided, or the network itself for an end reached by the clock. The key that asked is the one
  it waits for.
  """
  def tell(%{deps: d, actor: actor} = ctx, tx, %AccessRequest{} = r, text) do
    via = Context.provenance(d)
    now = Context.now(d)

    handoff =
      Handoff.add_message(
        %Handoff{
          id: Context.next_id(d, "handoff"),
          sender: actor.id,
          to: r.requester,
          agent: r.agent,
          anchor: %{type: :access_request, id: r.id},
          area: r.area,
          created_at: now,
          expires_at: DateTime.add(now, @handoff_days * 86_400)
        },
        %{
          by: actor.id,
          key: via[:via] || actor.id,
          key_id: via[:via_id] || actor.id,
          text: text,
          from_sender?: true,
          at: now
        }
      )

    :ok = d.handoffs.save(tx, handoff)

    event =
      Context.emit(ctx, tx, "HandoffSent", "handoff:#{handoff.id}", r.area, %{to: r.requester})

    Context.notify(ctx, tx, r.requester, event, "HandoffSent: #{handoff.id} in #{r.area}")
  end
end

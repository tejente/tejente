defmodule Tejente.Knowledge.Shared.Application.Routing do
  @moduledoc """
  Routing of domain events to subscriptions (ADR-012). Runs inside `Context.emit/6`, in the same transaction
  as the event, so notices go to the outbox atomically with it.
  """
  alias Tejente.Knowledge.Shared.Application.Context

  # What happens to workflows and cases (WF38, ADR-082); `CaseAttached` and `CaseDetached` are left out.
  @workflow_types ~w(WorkflowProposed WorkflowApproved WorkflowRejected WorkflowArchived
                     CaseStarted CaseAdvanced CaseBlocked CaseStalled CaseResumed CaseUpgraded
                     CaseFinished CaseCancelled)

  @category %{
    "VersionApproved" => :change,
    # only reaches area and query subscriptions
    "ClaimPublished" => :change,
    "ClaimArchived" => :change,
    # no subscription is matched: who was told of the archive is told by the undo itself (DE31)
    "ClaimArchiveUndone" => :change,
    "ClaimsMerged" => :change,
    # reaches the subscribers of the new area and of the claim; the old area's through `route_to_area/5`
    "ClaimMoved" => :change,
    "ClaimExpiryWarned" => :expiry,
    "ClaimExpired" => :expiry,
    "ClaimRenewed" => :expiry,
    "DisputeOpened" => :dispute,
    "DisputeEvidenceAdded" => :dispute,
    "DisputeEscalated" => :dispute,
    "DisputeResolved" => :dispute,
    "ClaimMarkedSuspect" => :suspicion,
    # documents in custody: no claim, so no subscription is matched; MCP events read them
    "DocumentDeposited" => :custody,
    "DocumentShared" => :custody,
    "DocumentRetired" => :custody,
    # work (request 17): no subscription is matched; MCP events read them by work
    "WorkCreated" => :work,
    "WorkAssigned" => :work,
    "WorkUnassigned" => :work,
    "WorkStateChanged" => :work,
    "WorkClosed" => :work,
    "WorkOverdue" => :work,
    "WorkDependenciesChanged" => :work,
    "WorkUnblocked" => :work,
    "HandoffSent" => :handoff,
    "HandoffReplied" => :handoff,
    "HandoffSuperseded" => :handoff,
    "SuspicionCleared" => :suspicion
  }
  # workflows and cases: no claim, so no subscription is matched; MCP events read them
  @category Map.merge(@category, Map.from_keys(@workflow_types, :workflow))

  @words %{change: "Changed", expiry: "Expiry", dispute: "Dispute", suspicion: "Suspicion"}

  @doc "The event types of workflows and cases that the MCP events give."
  def workflow_types, do: @workflow_types

  @doc "Which subscription category each event type belongs to."
  def category(type), do: Map.get(@category, type)

  def short(t), do: if(String.length(t) > 80, do: String.slice(t, 0, 77) <> "...", else: t)

  def route_to_subscribers(_ctx, _tx, %{type: "ClaimArchiveUndone"}), do: :ok

  def route_to_subscribers(%Context{deps: d} = ctx, tx, event) do
    with category when category != nil <- category(event.type),
         claim when claim != nil <- claim_of(d, tx, event) do
      now = Context.now(d)

      by_claim =
        if event.type == "ClaimPublished", do: [], else: d.subscriptions.for_claim(tx, claim.id)

      by_area =
        tx
        |> d.subscriptions.for_area(claim.area)
        |> Enum.filter(&(&1.target[:tag] in [nil, ""] or &1.target.tag in (claim.tags || [])))

      for sub <- by_claim ++ by_area,
          DateTime.compare(sub.until, now) == :gt and category in sub.events do
        summary = "#{@words[category]}: #{claim.id} \"#{short(claim.text)}\" (#{event.type})"
        notify_subscriber(ctx, tx, sub, event, claim, summary)
      end
    end

    :ok
  end

  @doc """
  The subscribers of `area` hear of a claim that left it (request 11): the move event already reached
  the subscribers of the claim and of its new area. One notice per person even if they follow both.
  """
  def route_to_area(%Context{deps: d} = ctx, tx, event, claim, area) do
    now = Context.now(d)

    for sub <- d.subscriptions.for_area(tx, area),
        sub.target[:tag] in [nil, ""] or sub.target.tag in (claim.tags || []),
        DateTime.compare(sub.until, now) == :gt and :change in sub.events do
      summary =
        "Changed: #{claim.id} \"#{short(claim.text)}\" moved out of #{area} to #{claim.area}"

      notify_subscriber(ctx, tx, sub, event, claim, summary)
    end

    :ok
  end

  @doc "New claims are compared with subscribed queries (called by publication, which has the vector)."
  def route_to_query_subscribers(%Context{deps: d} = ctx, tx, event, claim, vector) do
    now = Context.now(d)
    model = d.embedder.model(d.scope)

    for sub <- d.subscriptions.near_queries(tx, vector, d.config.subscription_similarity),
        Map.has_key?(sub.target, :query) and sub.target.model == model,
        DateTime.compare(sub.until, now) == :gt and :change in sub.events,
        sub.target[:areas] in [nil, []] or claim.area in sub.target.areas do
      notify_subscriber(
        ctx,
        tx,
        sub,
        event,
        claim,
        "New on \"#{sub.target.query}\": #{claim.id} \"#{short(claim.text)}\""
      )
    end

    :ok
  end

  # notes and translations are not news
  defp notify_subscriber(_ctx, _tx, _sub, %{type: "ClaimPublished"}, %{kind: kind}, _summary)
       when kind != :claim, do: :ok

  defp notify_subscriber(%Context{deps: d} = ctx, tx, sub, event, claim, summary) do
    actor = Context.resolve(d, sub.recipient)

    if actor && Context.can_see?(d, actor, claim),
      do: Context.notify(ctx, tx, sub.recipient, event, summary, claim.id)
  end

  defp claim_of(d, tx, %{stream: "claim:" <> id}), do: d.claims.get(tx, id)

  defp claim_of(d, tx, %{stream: "dispute:" <> id}) do
    case d.disputes.get(tx, id) do
      nil -> nil
      dispute -> d.claims.get(tx, dispute.claim)
    end
  end

  defp claim_of(_d, _tx, _event), do: nil
end

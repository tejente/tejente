defmodule Tejente.Knowledge.Pending.Application.Sources.Handoff do
  @moduledoc """
  The handoffs that wait for this key (HO4, as `inbox` and `whoami` count them): those received and the
  replies to those sent, not acknowledged. One whose anchor the actor does not see is not here. A handoff
  near its end stays one item, with its date. The handoff of an assignment is not here for a key that cannot
  take the work (WK21).
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Handoffs.Application.Support
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Pending.Application.PendingSource
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Work.Application.{Notify, Waiting}
  alias Tejente.Knowledge.Work.Domain.Work

  @permission "knowledge.handoff.read"

  @impl true
  def type, do: :handoff

  @impl true
  def permission, do: @permission

  # Its own events, and those after which what it is about may be seen by others or by nobody: one list
  # for each kind of anchor. What no event tells (roles, delegations, grants, the policy of an area) is in
  # the fingerprint of the tray; what ends by the clock, in `next_change/2`.
  @own ~w(HandoffSent HandoffReplied HandoffAcknowledged HandoffSuperseded HandoffExpired)
  @anchors [
    claim: ~w(ClaimPublished VersionApproved ClaimRejected ClaimMoved ClaimArchived ClaimsMerged
              ClaimRenewed ClaimExpired ClaimMarkedSuspect SuspicionCleared DisputeOpened
              DisputeResolved ClaimArchiveUndone ClaimRejectionUndone),
    document: ~w(DocumentDeposited DocumentShared DocumentRetired),
    gap: ~w(GapRegistered GapRepeated GapPredicted GapPromoted GapAssigned GapProposed GapResolved
            GapClosed GapReopened),
    work: ~w(WorkCreated WorkAssigned WorkUnassigned WorkStateChanged WorkClosed WorkClaimed
             WorkDependenciesChanged WorkUnblocked),
    skill: ~w(SkillVersionPublished SkillVersionApproved SkillVersionRejected SkillVersionRetired
              SkillArchived SkillReactivated),
    area: ~w(AreaCreated AreaPolicyChanged AreaRetired),
    access_request: ~w(AccessRequested AccessGranted AccessRejected AccessRevoked AccessExpired),
    deletion: ~w(EntityDeleted)
  ]

  @impl true
  def events, do: @own ++ Enum.flat_map(@anchors, &elem(&1, 1))

  @doc "`{handoff, area of its anchor}` of those of `handoffs` that wait for this key."
  def waiting(d, q, handoffs) do
    mine = mine(q, handoffs)
    seen(d, q, mine, Support.works(d, mine))
  end

  defp mine(q, handoffs),
    do:
      Enum.filter(
        handoffs,
        &(not Handoff.expired?(&1, q.now) and Handoff.pending?(&1, q.actor, q.key, q.available))
      )

  # `works` are those the handoffs are about, read once by the caller (PF5).
  defp seen(d, q, mine, works) do
    withheld = withheld(d, q, mine, works)

    for h <- mine,
        not MapSet.member?(withheld, h.id),
        area = Support.anchor_area(d, q.actor, h.anchor, works),
        do: {h, area}
  end

  # The work of an assignment this key cannot take: nil for anything else.
  defp assigned_work(works, q, %{anchor: %{type: :work, id: id}} = h) do
    with %Work{} = work <- works[id],
         true <- Notify.assignment?(h, id, q.actor.id, %{by: h.sender, at: h.created_at}),
         do: work,
         else: (_ -> nil)
  end

  defp assigned_work(_works, _q, _handoff), do: nil

  # The ids of the assignments this key cannot take. That of a work that waits stays, as a notice (WK34):
  # which of them wait is read for all at once.
  defp withheld(d, q, handoffs, works) do
    held =
      for h <- handoffs,
          work = assigned_work(works, q, h),
          work != nil and Work.open?(work),
          not Work.may_take?(work, q.actor.id, q.key, q.now, q.available),
          do: {h.id, work}

    waits = Waiting.waiting_ids(d, held |> Enum.map(&elem(&1, 1)) |> Enum.uniq_by(& &1.id))

    for {id, work} <- held, not MapSet.member?(waits, work.id), into: MapSet.new(), do: id
  end

  # When a lease that withholds a handoff lapses.
  defp lease_end(works, q, h) do
    with %Work{} = work <- assigned_work(works, q, h),
         %{expires_at: at} <- Work.live_claim(work, q.now, q.actor.id, q.available),
         do: [at],
         else: (_ -> [])
  end

  @doc "The handoffs the member sent or received, themselves or by a role: the only ones that may wait for them."
  def all(d, q), do: d.handoffs.list(d.scope, %{sides: [q.actor.id | q.actor.roles]})

  @doc "The handoffs of `ids` that exist."
  def fetch(d, ids), do: d.handoffs.get_many(d.scope, ids)

  @doc "The handoffs a source reads: all those of the member, or only the ones its `items` cover."
  def covered(d, q, :all), do: all(d, q)

  def covered(d, _q, items),
    do: fetch(d, for(%{covers: covers} <- items, {:handoff, id} <- covers, do: id))

  @impl true
  def items(d, q, only) do
    handoffs = if only == :all, do: all(d, q), else: fetch(d, Enum.map(only, & &1.id))

    for {h, area} <- waiting(d, q, handoffs) do
      %Item{
        type: :handoff,
        id: h.id,
        area: area,
        since: List.last(h.messages).at,
        urgency: :blocks,
        expires_at: h.expires_at,
        raw: h
      }
    end
  end

  # A handoff leaves at its end, whether or not the process that marks it has run; one about a document
  # also when the share that showed the document ends.
  @impl true
  def next_change(d, q) do
    all = all(d, q)
    works = Support.works(d, all)

    d
    |> seen(q, mine(q, all), works)
    |> Enum.flat_map(fn {h, _} -> [h.expires_at | share_end(d, q, h.anchor)] end)
    |> Enum.concat(Enum.flat_map(all, &lease_end(works, q, &1)))
    |> Enum.reject(&is_nil/1)
    |> Enum.min(DateTime, fn -> nil end)
  end

  defp share_end(d, q, %{type: :document, id: id}),
    do: [Document.next_share_end(d.documents.get(d.scope, id), q.now)]

  defp share_end(_d, _q, _anchor), do: []

  @impl true
  def present(_d, _q, items) do
    for %{raw: h} = item <- items do
      %{
        item
        | summary: PendingSource.line(said(List.last(h.messages))),
          view: view(h),
          closes_with:
            PendingSource.closes("handoff", "ack", %{"handoffId" => item.id}, ["requestId"])
      }
    end
  end

  defp view(h) do
    message = List.last(h.messages)
    label = if message.from_sender?, do: :handoff, else: :reply

    %{label: label, text: message.text, by: message.by, open: {h.anchor.type, h.anchor.id}}
  end

  defp said(%{from_sender?: true} = message), do: "From #{message.by}: #{message.text}"
  defp said(reply), do: "Reply from #{reply.by} to your handoff: #{reply.text}"
end

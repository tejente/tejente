defmodule Tejente.Knowledge.Gaps.Application.ReportGap do
  @moduledoc """
  report_gap: record a question without a current answer, so the area owner can
  cover it (ADR-008). Repeated questions join the
  same gap; predicted gaps are promoted to real ones. "Repeated" means similar
  in meaning and asking for the same thing in words (ADR-029).

  `cmd` (snake_case): `request_id`, `question`,
  `suggested_area`, `context` (who asked and what for) and `may_know` (up to 3 actor ids of members who may
  know the answer). `context` and `may_know` are kept in the event, not in the gap: whoever decides the gap
  reads them (`ReviewQueue`), and nobody is told that they were named (GA10).

  Returns `{:ok, %{gap_id, is_new, promoted, count}}` plus `area` and
  `assigned_to` when the actor may see the area, or `{:error, %DomainError{}}`.
  No notice goes to the owner: gaps reach the owner's inbox and digest.

  `suggested_area` may name a `discoverable` area the actor cannot read (DS6, ADR-068): the door already
  told them that it exists and who owns it, so the gap is assigned there and only the gap and the area come
  back (never whether the question was already there, nor how many asked it). A gap of an area the actor does
  not read is matched only when they name that area as a door: otherwise they register their own, as if it
  did not exist. An `invisible` area is
  `area_not_found` as before, and an area is never inferred from a claim the actor cannot read.
  """
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, SimilarGaps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_may_know 3
  @unassigned SimilarGaps.unassigned()
  @matchable SimilarGaps.matchable()

  @doc "Lock name for gaps that have no area yet."
  def unassigned, do: @unassigned

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> report(d, actor_id, cmd) end)

  defp report(d, actor_id, cmd) do
    key = Context.idempotency_key("report_gap", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> report_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp report_new(d, actor_id, cmd, key) do
    question = normalize(cmd[:question])
    if question == "", do: Context.fail!(:question_required, "A question is required")
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    suggested = cmd[:suggested_area]
    may_know = may_know!(d, cmd[:may_know])

    if suggested && !reachable?(d, actor, suggested),
      do: Context.fail!(:area_not_found, "Area #{suggested} not found")

    [vector] = Context.embed!(d, [question], :query)

    existing =
      SimilarGaps.find_similar_gap(d, question, vector, actor, suggested) ||
        SimilarGaps.find_closed_duplicate(d, question, vector, actor, suggested)

    area = (existing && existing.area) || suggested || infer_area(d, actor, vector)
    :ok = area_writable!(d, area)

    w = %{
      ctx: Context.new(d, actor),
      cmd: cmd,
      key: key,
      question: question,
      vector: vector,
      may_know: may_know
    }

    d.uow.in_area(d.scope, area || @unassigned, &record(d, &1, w, existing, area))
  end

  # Members of the network, whatever they read: saying whether one reads the area would tell about them.
  defp may_know!(_d, nil), do: []

  defp may_know!(d, ids) when is_list(ids) do
    ids = Enum.uniq(ids)

    if length(ids) > @max_may_know,
      do: Context.fail!(:invalid_input, "mayKnow takes at most #{@max_may_know} people")

    for id <- ids, do: member!(d, id)
  end

  defp may_know!(_d, _other), do: not_actor_ids!()

  defp member!(d, id) when is_binary(id) do
    if Context.resolve(d, id),
      do: id,
      else:
        Context.fail!(
          :unknown_member,
          "mayKnow: #{id} is not a member of this network. Leave that id out and send it again."
        )
  end

  defp member!(_d, _id), do: not_actor_ids!()

  defp not_actor_ids!, do: Context.fail!(:invalid_input, "mayKnow is a list of actor ids")

  defp area_writable!(_d, nil), do: :ok

  defp area_writable!(d, id) do
    case d.areas.get(d.scope, id) do
      nil -> :ok
      area -> Context.writable_area!(d, area)
    end
  end

  defp normalize(nil), do: ""
  defp normalize(question), do: question |> String.trim() |> String.replace(~r/\s+/u, " ")

  # An area the actor reads, or one that is a door for them (DS6): never an `invisible` one.
  defp reachable?(d, actor, id),
    do: Context.can_see_area?(d, actor, id) or d.access.door?(d.scope, actor, id)

  defp record(d, tx, w, existing, area) do
    actor = w.ctx.actor
    current = if existing, do: d.gaps.get(tx, existing.id)

    {gap, event} = apply_gap(d, tx, current, area, actor, w)

    :ok = d.gaps.save(tx, gap)

    data = %{question: w.question, context: w.cmd[:context], count: gap.count}
    data = if w.may_know == [], do: data, else: Map.put(data, :may_know, w.may_know)
    Context.emit(w.ctx, tx, event, "gap:#{gap.id}", gap.area, data)

    # The gap may belong to an area this actor cannot see: do not say which, unless it is a door.
    shown = if gap.area && reachable?(d, actor, gap.area), do: gap.area

    res = answer(d, actor, gap, event, shown)

    :ok = d.idempotency.save(tx, w.key, res)
    res
  end

  # What the one who asked gets back. An area they read answers as always. An area that is a door for them
  # (DS6) only confirms the gap and the area: whether the question was already there and how many asked it
  # would say how much that area knows, so it stays out.
  defp answer(d, actor, gap, event, shown) do
    owner = shown && d.areas.get(d.scope, shown).owner

    if shown && not Context.can_see_area?(d, actor, shown) do
      %{gap_id: gap.id, area: shown, assigned_to: owner}
    else
      Context.compact(%{
        gap_id: gap.id,
        is_new: event == "GapRegistered",
        promoted: event == "GapPromoted",
        reopened: if(event == "GapReopened", do: true),
        count: gap.count,
        area: shown,
        assigned_to: owner
      })
    end
  end

  defp join(current, area, actor) do
    requesters =
      if actor.id in current.requesters,
        do: current.requesters,
        else: current.requesters ++ [actor.id]

    promote = current.state == :predicted

    gap = %{
      current
      | area: current.area || area,
        kind: :real,
        state: if(promote, do: :open, else: current.state),
        requesters: requesters,
        count: length(requesters),
        roles: Enum.uniq(current.roles ++ actor.roles)
    }

    {gap, if(promote, do: "GapPromoted", else: "GapRepeated")}
  end

  defp apply_gap(d, tx, current, area, actor, w) do
    cond do
      current && current.state in @matchable -> join(current, area, actor)
      # A question the owner closed as duplicate comes back to its canonical gap (ADR-036).
      current && current.state == :closed -> reopen(current, area, actor)
      true -> register(d, tx, w.question, w.vector, area, actor)
    end
  end

  defp reopen(current, area, actor) do
    requesters =
      if actor.id in current.requesters,
        do: current.requesters,
        else: current.requesters ++ [actor.id]

    gap = %{
      current
      | area: current.area || area,
        kind: :real,
        state: :open,
        close_reason: nil,
        canonical_gap_id: nil,
        closed_at: nil,
        requesters: requesters,
        count: length(requesters),
        roles: Enum.uniq(current.roles ++ actor.roles)
    }

    {gap, "GapReopened"}
  end

  defp register(d, tx, question, vector, area, actor) do
    model = d.embedder.model(d.scope)

    gap = %Gap{
      id: Context.next_id(d, "gap"),
      question: question,
      vector: vector,
      vector_model: model,
      area: area,
      kind: :real,
      state: :open,
      origin: :reported,
      requesters: [actor.id],
      roles: actor.roles,
      count: 1
    }

    :ok = d.vectors.upsert(tx, gap.id, vector, %{kind: :gap, area: area, model: model})
    {gap, "GapRegistered"}
  end

  defp nearest_claims(d, actor, vector) do
    case Context.readable_areas(d, actor) do
      nil -> d.vectors.nearest(d.scope, vector, 5, %{kinds: [:claim]})
      [] -> []
      areas -> d.vectors.nearest(d.scope, vector, 5, %{kinds: [:claim], areas: areas})
    end
  end

  # Area of the most similar claim the actor can see, if similar enough.
  # Otherwise the gap stays unassigned.
  defp infer_area(d, actor, vector) do
    d
    |> nearest_claims(actor, vector)
    |> Enum.take_while(&(&1.score >= d.config.area_confidence))
    |> Enum.find_value(fn hit ->
      claim = d.claims.get(d.scope, hit.id)
      if claim && Context.can_see?(d, actor, claim), do: claim.area
    end)
  end
end

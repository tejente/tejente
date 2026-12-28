defmodule Tejente.Knowledge.History.Application.ListActivity do
  @moduledoc """
  Actividad (redesign F5, AC2–AC6): what the agents of a network did, newest first, in pages. It merges
  the question log (`usage`), the domain events and, for the cost, the AI log, into one list of items.

  `cmd`, all optional:
  - `scope`: `:mine` (default) the actions of the actor's own keys, or `:network` every agent's.
  - `period`: days back, `1`, `7` (default) or `30`.
  - `kind` (`:ask`, `:propose`, `:dispute`, `:decide`, `:doc`, `:work`), `result` (`:ok`, `:gap`,
    `:pending`, `:no`), `area`, `agent` (a key's name, or `:unidentified`) and `keywords` (every word must
    appear in the agent, the owner's name or the text of the item; `names` maps actor ids to names).
  - `limit` (1–20, default 20) and `cursor`.

  `opts`: `network_costs` says the delivery edge let this actor read what the whole network spent; the
  cost tile of `:network` is only answered then.

  Returns `{:ok, %{items, total, next_cursor, tiles, agents, unidentified, truncated}}`. `total` and the
  `tiles` (`actions`, `asks`, `gaps`, `proposals`, `cost`) count every match, not only the page.

  What reaches the answer is decided here, not by the screen (AC4):
  - Another person's question has its area and result and **no text**, and its words are not searched.
  - What concerns an area, claim, document or work the actor cannot see is neither listed nor counted.
  - A handoff is listed only for who sent it or received it.
  - What a person did from a screen after F5 (`human`) is not an agent's: it is left out. An entry with
    neither `via` nor `human` was written before F5 and is listed as unidentified.

  The window is read once, newest first, up to `@cap` rows of each log; `truncated` says it was cut.
  """
  alias Tejente.Knowledge.Documents.Application.Viewer
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Words}

  @cap 10_000
  @default_limit 20
  @periods [1, 7, 30]
  @kinds [:ask, :propose, :dispute, :decide, :doc, :work]
  @results [:ok, :gap, :pending, :no]
  @event_types ~w(ProposalCreated ClaimPublished VersionApproved ClaimRejected DisputeOpened
    DisputeResolved DocumentDeposited ImportStarted ImportCompleted ImportFailed WorkCreated WorkClosed
    WorkAssigned HandoffSent HandoffReplied HandoffAcknowledged HandoffSuperseded
    ClaimArchiveUndone ClaimRejectionUndone)
  @info_keys ~w(type reason outcome to version location)a

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd, opts) end)

  defp list(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    now = Context.now(d)
    q = query!(cmd)
    from = DateTime.add(now, -q.period * 86_400, :second)

    # what a person did from a screen, and (in "mine") what others did, never leaves the store
    narrow = %{agent_made: true, actor: if(q.scope == :mine, do: actor.id)}
    events = d.events.recent(d.scope, Map.merge(narrow, %{types: @event_types, from: from}), @cap)
    usage = d.usage.activity(d.scope, Map.merge(narrow, %{from: from, limit: @cap}))
    facts = facts(d, events)

    visible =
      (Enum.map(events, &event_item(&1, facts)) ++ Enum.map(usage, &ask_item(&1)))
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(&(agent_made?(&1) and (q.scope == :network or &1.actor == actor.id)))
      |> reveal(d, actor)

    matching = Enum.filter(visible, &wanted?(&1, q))
    {shown, next} = page(matching, q)

    %{
      items: enrich(d, shown),
      total: length(matching),
      next_cursor: next,
      tiles: tiles(matching, cost(d, q, actor, now, from, opts)),
      agents:
        visible |> Enum.map(& &1.via) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort(),
      unidentified: Enum.any?(visible, &is_nil(&1.via)),
      truncated: length(events) >= @cap or length(usage) >= @cap
    }
  end

  # ── the question ────────────────────────────────────────────────────────────────────────────

  defp query!(cmd) do
    period = cmd[:period] || 7
    limit = cmd[:limit] || @default_limit
    scope = cmd[:scope] || :mine

    check!(period in @periods, "period is #{Enum.join(@periods, ", ")} days")

    check!(
      is_integer(limit) and limit in 1..@default_limit,
      "limit must be between 1 and #{@default_limit}"
    )

    check!(scope in [:mine, :network], "scope is mine or network")
    check!(is_nil(cmd[:kind]) or cmd.kind in @kinds, "unknown kind")
    check!(is_nil(cmd[:result]) or cmd.result in @results, "unknown result")

    %{
      scope: scope,
      period: period,
      limit: limit,
      kind: cmd[:kind],
      result: cmd[:result],
      area: cmd[:area],
      agent: cmd[:agent],
      words: Words.split(Enum.join(cmd[:keywords] || [], " ")),
      names: cmd[:names] || %{},
      cursor: Page.cursor!(:activity, cmd[:cursor], &is_tuple/1)
    }
  end

  defp check!(true, _message), do: :ok
  defp check!(false, message), do: Context.fail!(:invalid_input, message)

  # ── facts of the window: how proposals, disputes, imports and handoffs ended ───────────────────

  defp facts(d, events) do
    publish_streams =
      for(%{event: %{type: "ClaimPublished", stream: s}} <- events, do: s) |> Enum.uniq()

    %{
      by_stream: events |> Enum.map(& &1.event) |> Enum.group_by(& &1.stream),
      approved:
        for(
          %{event: %{type: "VersionApproved"} = e} <- events,
          candidate = e.data[:candidate],
          into: MapSet.new(),
          do: candidate
        ),
      proposed: d.events.first_of(d.scope, publish_streams, ["ProposalCreated"])
    }
  end

  defp ended?(facts, stream, types),
    do: facts.by_stream |> Map.get(stream, []) |> Enum.any?(&(&1.type in types))

  # the window is read newest first: a rejection counts while no later undo took it back
  defp rejected?(facts, stream) do
    types = ["ClaimRejected", "ClaimRejectionUndone"]
    last = facts.by_stream |> Map.get(stream, []) |> Enum.find(&(&1.type in types))
    last != nil and last.type == "ClaimRejected"
  end

  # ── items ────────────────────────────────────────────────────────────────────────────────────

  defp event_item(%{seq: seq, event: e}, facts) do
    base = %{
      id: "event:#{seq}",
      key: {-at_us(e.at), 0, -seq},
      at: e.at,
      actor: e.actor,
      via: e.data[:via],
      via_id: e.data[:via_id],
      human: e.data[:human] == true,
      area: e.area,
      info: Map.take(e.data, @info_keys)
    }

    case classify(e, facts) do
      nil ->
        nil

      {kind, verb, result, subject} ->
        Map.merge(base, %{kind: kind, verb: verb, result: result, subject: subject})
    end
  end

  defp classify(%{type: "ProposalCreated"} = e, facts) do
    id = id_of(e.stream)

    result =
      cond do
        rejected?(facts, e.stream) -> :no
        ended?(facts, e.stream, ["ClaimPublished"]) or MapSet.member?(facts.approved, id) -> :ok
        true -> :pending
      end

    {:propose, :proposed, result, {:claim, id}}
  end

  defp classify(%{type: "ClaimPublished"} = e, facts) do
    if Map.has_key?(facts.proposed, e.stream),
      do: {:decide, :approved, :ok, {:claim, id_of(e.stream)}},
      else: {:propose, :published, :ok, {:claim, id_of(e.stream)}}
  end

  defp classify(%{type: "VersionApproved"} = e, _),
    do: {:decide, :approved, :ok, {:claim, id_of(e.stream)}}

  defp classify(%{type: "ClaimRejected"} = e, _),
    do: {:decide, :rejected, :no, {:claim, id_of(e.stream)}}

  defp classify(%{type: "ClaimArchiveUndone"} = e, _),
    do: {:decide, :archive_undone, :ok, {:claim, id_of(e.stream)}}

  defp classify(%{type: "ClaimRejectionUndone"} = e, _),
    do: {:decide, :rejection_undone, :ok, {:claim, id_of(e.stream)}}

  defp classify(%{type: "DisputeOpened"} = e, facts) do
    result = if ended?(facts, e.stream, ["DisputeResolved"]), do: :ok, else: :pending

    # a purged event (an entity was deleted) has no claim any more: it is not an activity to show
    if claim = e.data[:claim], do: {:dispute, :disputed, result, {:claim, claim}}
  end

  defp classify(%{type: "DisputeResolved"} = e, _),
    do: {:decide, :resolved, :ok, {:dispute, id_of(e.stream)}}

  defp classify(%{type: "DocumentDeposited"} = e, _),
    do: {:doc, :deposited, :ok, {:document, id_of(e.stream)}}

  defp classify(%{type: "ImportStarted"} = e, facts) do
    result =
      cond do
        ended?(facts, e.stream, ["ImportCompleted"]) -> :ok
        ended?(facts, e.stream, ["ImportFailed"]) -> :no
        true -> :pending
      end

    {:doc, :imported, result, {:import, id_of(e.stream)}}
  end

  defp classify(%{type: "WorkCreated"} = e, _),
    do: {:work, :work_created, :ok, {:work, id_of(e.stream)}}

  defp classify(%{type: "WorkClosed"} = e, _),
    do: {:work, :work_closed, :ok, {:work, id_of(e.stream)}}

  defp classify(%{type: "WorkAssigned"} = e, _),
    do: {:work, :work_assigned, :ok, {:work, id_of(e.stream)}}

  # A replaced one is told as such and waits for nobody (HO15); its `HandoffSuperseded` is not another item.
  defp classify(%{type: "HandoffSent"} = e, facts) do
    {verb, result} =
      cond do
        ended?(facts, e.stream, ["HandoffSuperseded"]) -> {:handoff_superseded, :no}
        ended?(facts, e.stream, ["HandoffAcknowledged"]) -> {:handoff_sent, :ok}
        true -> {:handoff_sent, :pending}
      end

    {:work, verb, result, {:handoff, id_of(e.stream)}}
  end

  defp classify(%{type: "HandoffReplied"} = e, _),
    do: {:work, :handoff_replied, :ok, {:handoff, id_of(e.stream)}}

  defp classify(_event, _facts), do: nil

  defp ask_item(%{seq: seq, entry: e}) do
    %{
      id: "ask:#{seq}",
      key: {-at_us(e.at), 1, -seq},
      at: e.at,
      actor: e.actor,
      via: e[:via],
      via_id: e[:via_id],
      human: e[:human] == true,
      kind: :ask,
      verb: :asked,
      area: List.first(e[:areas] || []),
      result: if(e[:answered], do: :ok, else: :gap),
      subject: {:ask, e},
      info: %{}
    }
  end

  defp agent_made?(item), do: not item.human
  defp id_of(stream), do: stream |> String.split(":", parts: 2) |> List.last()
  defp at_us(at), do: DateTime.to_unix(at, :microsecond)

  # ── what the actor may see, and the text that comes with it (AC4) ────────────────────────────

  defp reveal(items, d, actor) do
    {revealed, _cache} =
      Enum.flat_map_reduce(items, prefetch(items, d), fn item, cache ->
        case disclose(item, d, actor, cache) do
          {nil, cache} -> {[], cache}
          {item, cache} -> {[item], cache}
        end
      end)

    revealed
  end

  defp disclose(%{subject: {:ask, entry}} = item, d, actor, cache) do
    {area, cache} = ask_area(item, entry, d, cache)

    if area && not Context.can_see_area?(d, actor, area) do
      {nil, cache}
    else
      object = if item.actor == actor.id, do: entry[:question]
      {done(item, area, object, nil), cache}
    end
  end

  defp disclose(%{subject: {:handoff, id}} = item, d, actor, cache) do
    mine? = item.actor == actor.id or item.info[:to] == actor.id

    if mine? and (is_nil(item.area) or Context.can_see_area?(d, actor, item.area)),
      do: {done(item, item.area, nil, {:handoff, id}), cache},
      else: {nil, cache}
  end

  defp disclose(%{subject: subject} = item, d, actor, cache) do
    {found, cache} = fetch(subject, d, cache)

    case found && seen(subject, found, item, d, actor) do
      {area, object} -> {done(item, item.area || area, object, link_of(subject, found)), cache}
      _ -> {nil, cache}
    end
  end

  # One read per kind of thing, not one per item: a page is built from thousands of items.
  defp prefetch(items, d) do
    subjects = for %{subject: {kind, id}} <- items, do: {kind, id}

    claim_ids =
      Enum.uniq(
        for({:claim, id} <- subjects, do: id) ++
          for(%{subject: {:ask, %{result_ids: [first | _]}}, area: nil} <- items, do: first)
      )

    claims = claim_ids |> then(&d.claims.get_many(d.scope, &1)) |> Map.new(&{&1.id, &1})
    documents = d.documents.get_many(d.scope, Enum.uniq(for {:document, id} <- subjects, do: id))
    works = d.work.get_many(d.scope, Enum.uniq(for {:work, id} <- subjects, do: id))

    Map.new(
      Enum.map(claim_ids, &{{:claim, &1}, claims[&1]}) ++
        Enum.map(documents, &{{:document, &1.id}, &1}) ++ Enum.map(works, &{{:work, &1.id}, &1})
    )
    # what was asked for and not found is known to be missing; the rest is read when it is needed
    |> then(
      &Enum.reduce(subjects, &1, fn
        {kind, _} = s, acc when kind in [:claim, :document, :work] -> Map.put_new(acc, s, nil)
        _, acc -> acc
      end)
    )
  end

  defp seen({kind, _}, claim, _item, d, actor) when kind in [:claim, :dispute],
    do: if(Context.can_see?(d, actor, claim), do: {claim.area, claim.text})

  defp seen({:document, _}, document, _item, d, actor) do
    if Document.visible?(document, Viewer.of(d, actor, document.area)),
      do: {document.area, document.title}
  end

  defp seen({:work, _}, work, _item, d, actor),
    do: if(Context.can_see_area?(d, actor, work.area), do: {work.area, work.title})

  defp seen({:import, _}, :import, item, d, actor),
    do:
      if(is_nil(item.area) or Context.can_see_area?(d, actor, item.area),
        do: {item.area, item.info[:location]}
      )

  defp fetch({:import, _} = key, _d, cache), do: {:import, Map.put(cache, key, :import)}

  defp fetch(subject, d, cache) do
    case cache do
      %{^subject => found} ->
        {found, cache}

      _ ->
        found = lookup(subject, d)
        {found, Map.put(cache, subject, found)}
    end
  end

  defp lookup({:claim, id}, d), do: d.claims.get(d.scope, id)

  defp lookup({:dispute, id}, d) do
    case d.disputes.get(d.scope, id) do
      nil -> nil
      dispute -> d.claims.get(d.scope, dispute.claim)
    end
  end

  defp lookup({:document, id}, d), do: d.documents.get(d.scope, id)
  defp lookup({:work, id}, d), do: d.work.get(d.scope, id)

  defp ask_area(%{area: area}, _entry, _d, cache) when is_binary(area), do: {area, cache}

  defp ask_area(_item, %{result_ids: [first | _]}, d, cache) do
    {claim, cache} = fetch({:claim, first}, d, cache)
    {claim && claim.area, cache}
  end

  defp ask_area(_item, _entry, _d, cache), do: {nil, cache}

  defp link_of({:claim, id}, _found), do: {:claim, id}
  defp link_of({:dispute, _}, claim), do: {:claim, claim.id}
  defp link_of({:document, id}, _found), do: {:document, id}
  defp link_of({:work, id}, _found), do: {:work, id}
  defp link_of(_subject, _found), do: nil

  # `subject` carries what was read to decide this (an ask holds the whole stored question): only the
  # import job survives, for its cost, and `enrich` drops that too.
  defp done(item, area, object, link) do
    ref =
      case Map.get(item, :subject) do
        {:import, _} = import -> import
        _ -> nil
      end

    item |> Map.delete(:subject) |> Map.merge(%{area: area, object: object, link: link, ref: ref})
  end

  # ── filters, tiles and pages ─────────────────────────────────────────────────────────────────

  defp wanted?(item, q) do
    (!q.kind or item.kind == q.kind) and (!q.result or item.result == q.result) and
      (!q.area or item.area == q.area) and agent?(item, q.agent) and words?(item, q)
  end

  defp agent?(_item, nil), do: true
  defp agent?(item, :unidentified), do: is_nil(item.via)
  defp agent?(item, name), do: item.via == name

  defp words?(_item, %{words: []}), do: true

  defp words?(item, q) do
    owner = Map.get(q.names, item.actor, item.actor)
    haystack = Words.normalize(Enum.join([item.via, owner, item[:object]], " "))
    Enum.all?(q.words, &String.contains?(haystack, &1))
  end

  defp page(matching, q) do
    sorted = Enum.sort_by(matching, & &1.key)
    rest = if q.cursor, do: Enum.filter(sorted, &(&1.key > q.cursor)), else: sorted
    {shown, more} = Enum.split(rest, q.limit)
    {shown, if(more != [], do: Page.encode(:activity, List.last(shown).key))}
  end

  defp tiles(matching, cost) do
    %{
      actions: length(matching),
      asks: Enum.count(matching, &(&1.kind == :ask)),
      gaps: Enum.count(matching, &(&1.result == :gap)),
      proposals: Enum.count(matching, &(&1.kind == :propose)),
      cost: cost
    }
  end

  defp cost(d, %{scope: :mine}, actor, now, from, _opts),
    do: d.ai_usage.total(d.scope, %{from: from, to: now, actor_id: actor.id})

  defp cost(d, %{scope: :network}, _actor, now, from, %{network_costs: true}),
    do: d.ai_usage.total(d.scope, %{from: from, to: now})

  defp cost(_d, _q, _actor, _now, _from, _opts), do: nil

  # A document and an import show what their own calls cost.
  defp enrich(d, items) do
    docs = for %{link: {:document, id}} <- items, do: id
    jobs = for %{ref: {:import, id}} <- items, do: id
    doc_costs = d.ai_usage.cost_of(d.scope, :document_id, docs)
    job_costs = d.ai_usage.cost_of(d.scope, :job_id, jobs)

    Enum.map(items, fn item ->
      cost =
        case item do
          %{link: {:document, id}} -> doc_costs[id]
          %{ref: {:import, id}} -> job_costs[id]
          _ -> nil
        end

      item |> Map.drop([:key, :human, :ref]) |> Map.put(:cost, cost)
    end)
  end

  # ── cursor ───────────────────────────────────────────────────────────────────────────────────
end

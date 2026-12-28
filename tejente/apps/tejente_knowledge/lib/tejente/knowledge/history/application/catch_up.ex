defmodule Tejente.Knowledge.History.Application.CatchUp do
  @moduledoc """
  catch_up: what changed in the claims since a date the agent keeps (CH1-CH16, ADR-138). Read only: nothing
  is stored about who asked, and no model is called.

  Each claim the reader sees today, as it was then against how it is now (`History.Domain.Changes`). Without
  `area`, a summary: counts by area and kind, the #{10} most important changes and `next_since`. With it, the
  changes of that area in pages, up to what the first page saw.

  `cmd`: `since` (a `DateTime`, 7 days back without one, at most 90), `area`, and, with `area`, `limit`
  (20, up to 50) and `cursor`. A claim whose changes were all made by the calling key is left out.
  """
  alias Tejente.Knowledge.History.Domain.Changes
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Scope}

  @tag :catch_up
  @day_s 86_400
  @default_days 7
  @max_days 90
  # How far `next_since` goes back. A change takes its date when it is saved and is seen when its transaction
  # ends: a unit of work holds its connection 15 s at most (the default of the pool, which no write of a claim
  # changes). The rest is for two nodes whose clocks differ. It is a constant: it says nothing of what is
  # being saved. So an answer may have told any state saved up to that long after its `next_since`: the
  # next call compares with each of them, not only with the one at `since` (CH18).
  @margin_s 300
  @top 10
  @page 20
  @max_page 50
  @cut 280
  @hidden "(a claim you cannot see)"

  # the events that say a claim changed: an expiry warning, a link or a tag does not
  @explains %{
    new: ~w(ClaimPublished VersionApproved),
    changed: ~w(VersionApproved),
    moved: ~w(ClaimMoved),
    archived: ~w(ClaimArchived ClaimsMerged),
    disputed: ~w(DisputeOpened),
    in_doubt: ~w(ClaimMarkedSuspect DisputeResolved ClaimArchiveUndone SuspicionCleared),
    expired: ~w(ClaimExpired DisputeResolved ClaimArchiveUndone),
    valid_again: ~w(ClaimRenewed ClaimArchiveUndone SuspicionCleared DisputeResolved)
  }
  @types @explains |> Map.values() |> List.flatten() |> Enum.uniq()

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> catch_up(d, actor_id, cmd) end)

  defp catch_up(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    # one reading of the clock: the period, its limits and `next_since` come from it
    now = Context.now(d)
    area = cmd[:area]

    check!(d, actor, cmd)
    limit = Page.limit!(cmd[:limit], @page, @max_page)
    cursor = cursor!(cmd[:cursor], area, now)
    # the pages of a detail keep the period of the first one
    {since, until, after_key} = cursor || {since!(cmd[:since], now), nil, nil}
    if cursor && cmd[:since], do: same_period!(cmd[:since], since)
    reader = %{d: d, actor: actor, since: since}
    changes = changes(reader, until)

    period =
      if cursor || cmd[:since],
        do: %{since: since},
        else: %{since: since, period: "the last #{@default_days} days: no since was given"}

    result =
      if area,
        do: detail(reader, area, changes, {until, after_key, limit}),
        else: summary(reader, changes, DateTime.add(now, -@margin_s))

    Map.merge(period, result)
  end

  # an area that is not seen is one that does not exist (ADR-025)
  defp check!(d, actor, %{area: area}) when is_binary(area) do
    unless Context.can_see_area?(d, actor, area),
      do: Context.fail!(:area_not_found, "Area #{area} not found")
  end

  defp check!(_d, _actor, cmd) do
    if cmd[:cursor] || cmd[:limit],
      do:
        Context.fail!(:invalid_input, "limit and cursor page the changes of one area: send area")
  end

  # ── the period ─────────────────────────────────────────────────────────────

  defp since!(nil, now), do: DateTime.add(now, -@default_days * @day_s)

  defp since!(%DateTime{} = since, now) do
    cond do
      DateTime.after?(since, now) ->
        Context.fail!(:invalid_input, "since is in the future")

      DateTime.diff(now, since, :microsecond) > @max_days * @day_s * 1_000_000 ->
        Context.fail!(:invalid_input, "since is more than #{@max_days} days back")

      true ->
        since
    end
  end

  defp since!(_since, _now), do: Context.fail!(:invalid_input, "since must be a date and time")

  # the cursor carries the period: another one sent with it would be ignored, so it is refused
  defp same_period!(%DateTime{} = sent, since) do
    if DateTime.compare(sent, since) != :eq,
      do:
        Context.fail!(
          :invalid_input,
          "since is not that of the cursor: send the cursor alone, or with the same since"
        )
  end

  # A cursor holds numbers, never dates, and only of a period a first page could have had, with a day more
  # for a page asked right at the limit.
  defp cursor!(cursor, area, now) do
    now_us = DateTime.to_unix(now, :microsecond)
    oldest = now_us - (@max_days + 1) * @day_s * 1_000_000
    newest = now_us + @margin_s * 1_000_000

    valid? = fn
      {since, until, ^area, {rank, type, at, id}} ->
        Enum.all?([since, until, rank, type, at], &is_integer/1) and is_binary(id) and
          since >= oldest and since <= now_us and until >= since and until <= newest

      _ ->
        false
    end

    case Page.cursor!(@tag, cursor, valid?) do
      nil -> nil
      {since, until, _area, key} -> {instant(since), instant(until), key}
    end
  end

  defp instant(us), do: DateTime.from_unix!(us, :microsecond)

  # ── what changed ───────────────────────────────────────────────────────────

  # In the order they are told in, what the reader sees today and did not do with this key only.
  defp changes(%{d: d, since: since} = r, until) do
    settled = DateTime.add(since, @margin_s)
    mine = Scope.caller(d.scope)[:api_key_id]

    rows =
      for row <- d.claims.changes(d.scope, since, until, settled),
          visible?(r, row) and visible?(r, row.now),
          row = from(r, row),
          # of the others, what the key left since may still differ (CH19)
          mine != nil or row.legacy? or compare(row, []).kinds != [],
          do: row

    {events, disputes} = read_events(r, rows)
    left = left_by(d, mine, events, until)
    seen = seen_areas(r, events)

    for row <- rows,
        of_claim = Map.get(events, row.id, []),
        row = legacy(r, row, of_claim),
        row = compare(row, visible(r, Map.get(left, row.id, []))),
        row.kinds != [],
        not own?(mine, row.kinds, of_claim) do
      told = Enum.filter(of_claim, &MapSet.member?(seen, &1.area))

      Map.merge(row, %{
        at: changed_at(r, row, told, of_claim),
        events: told,
        disputes: Map.get(disputes, row.id, [])
      })
    end
    |> Enum.sort_by(&Changes.key/1)
  end

  # What the calling key left after each of its saves, dated by its events: it knows those states, so what
  # somebody else took back from one of them is told (CH19). One read, one of each different state.
  defp left_by(_d, nil, _events, _until), do: %{}

  defp left_by(d, mine, events, until) do
    wanted =
      for {id, of_claim} <- events, event <- of_claim, data(event)[:via_id] == mine, uniq: true do
        {id, event.at}
      end

    d.claims.states_at(d.scope, wanted, until)
  end

  defp visible(r, states),
    do: for(state <- states, visible?(r, state), do: Map.put(state, :at_save, state.at))

  defp visible?(%{d: d, actor: actor}, %{area: area, visibility: visibility}),
    do: Context.can_see?(d, actor, %{area: area, context: [], visibility: visibility})

  # What it is compared with: how it was at `since` and each state saved within the margin after it,
  # those the reader could see. One that came from where the reader does not see was not there for them.
  # One with no save of that date was not there if it was born since then; an older one is left to what its
  # events say (`legacy/3`). One saved out of their sight within the margin may have been so when they
  # asked, and nothing of it told: it counts as absent too (`gone?`).
  defp from(r, row) do
    change = %{
      id: row.id,
      area: row.now.area,
      type: row.now.type,
      now: row.now,
      saved_at: row.at,
      margin: visible(r, row.margin),
      gone?: not Enum.all?(row.margin, &visible?(r, &1)),
      start: nil,
      from: %{},
      hidden?: false,
      legacy?: false,
      kinds: []
    }

    cond do
      row.before && visible?(r, row.before) ->
        %{change | start: Map.put(row.before, :at_save, r.since)}

      row.before ->
        %{change | hidden?: true}

      born?(row.first, r.since) ->
        change

      true ->
        %{change | legacy?: true}
    end
  end

  # oldest first; nothing before them all for one that was out of sight within the margin
  defp earlier(%{start: start, gone?: gone?} = change, left) do
    states = Enum.sort_by(change.margin ++ left, & &1.at_save, DateTime)
    if gone?, do: [nil, start | states], else: [start | states]
  end

  # Against how it was at `since`, the states of the margin and those the key left. `hidden?` marks one
  # told only because it was not there for the reader: of what it was, nothing is said.
  defp compare(%{start: start} = change, left) do
    hidden? = change.hidden? or change.gone?

    case Changes.against(earlier(change, left), change.now) do
      # out of sight at the date and archived now: the reader may hold it from before it left (CH18)
      :same when hidden? and change.now.state == :archived ->
        %{change | from: %{}, kinds: [:archived]}

      :same ->
        %{change | from: %{}, kinds: []}

      {:differs, kinds, from} ->
        kinds = if start == nil and not change.hidden?, do: Changes.born(kinds), else: kinds
        only_new? = Enum.all?(Map.values(from), &is_nil/1)
        %{change | from: from, kinds: kinds, hidden?: hidden? and only_new?}
    end
  end

  # Every claim is saved first as a proposal; a published one with no such save dates from its publication.
  defp born?(%{state: :proposed}, _since), do: true

  defp born?(%{version: 1, valid_from: %DateTime{} = from}, since),
    do: DateTime.diff(since, from) < @margin_s

  defp born?(_first, _since), do: false

  # A claim older than its saves (imported) is compared with what its events of the period say it was.
  defp legacy(_r, %{legacy?: false} = row, _events), do: row

  defp legacy(r, %{now: now} = row, events) do
    moved_from = Enum.find_value(events, &(&1.type == "ClaimMoved" && data(&1)[:from]))

    before = %{
      state: state_before(now.state, events),
      area: moved_from || now.area,
      same_text?: not Enum.any?(events, &(&1.type == "VersionApproved")),
      at_save: r.since
    }

    if moved_from && not Context.can_see_area?(r.d, r.actor, moved_from),
      do: %{row | hidden?: true},
      else: %{row | start: before}
  end

  # The first event of the period that opens or closes a state says where the claim was: what opens one
  # found it active, what closes it found it in it.
  @states_left %{
    "ClaimArchived" => :active,
    "ClaimsMerged" => :active,
    "DisputeOpened" => :active,
    "ClaimMarkedSuspect" => :active,
    "ClaimExpired" => :active,
    "ClaimArchiveUndone" => :archived,
    "SuspicionCleared" => :suspect,
    "DisputeResolved" => :disputed
  }

  defp state_before(now, events), do: Enum.find_value(events, now, &@states_left[&1.type])

  # One read of the disputes and one of the events, however many claims changed.
  defp read_events(_r, []), do: {%{}, %{}}

  defp read_events(%{d: d, since: since}, rows) do
    ids = Enum.map(rows, & &1.id)
    wanted = MapSet.new(ids)

    disputes = d.disputes.involving(d.scope, ids)

    claims_of =
      Map.new(disputes, fn dispute ->
        {"dispute:#{dispute.id}",
         Enum.filter([dispute.claim, dispute.against], &MapSet.member?(wanted, &1))}
      end)

    streams = Enum.map(ids, &"claim:#{&1}") ++ Map.keys(claims_of)

    events =
      d.scope
      |> d.events.changes_of(streams, @types, since)
      |> Enum.flat_map(fn
        %{stream: "claim:" <> id} = event -> [{id, event}]
        event -> Enum.map(Map.get(claims_of, event.stream, []), &{&1, event})
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    by_claim =
      for dispute <- disputes,
          id <- [dispute.claim, dispute.against],
          MapSet.member?(wanted, id),
          reduce: %{} do
        acc -> Map.update(acc, id, [dispute], &(&1 ++ [dispute]))
      end

    {events, by_claim}
  end

  # What was said in an area the reader does not see is not repeated.
  defp seen_areas(%{d: d, actor: actor}, events) do
    events
    |> Map.values()
    |> Enum.flat_map(fn of_claim -> Enum.map(of_claim, & &1.area) end)
    |> Enum.uniq()
    |> Enum.filter(&(&1 && Context.can_see_area?(d, actor, &1)))
    |> MapSet.new()
  end

  # Left out only when there is something to say it: every event of it is of this key, and every kind of
  # change has one. Anything else may be somebody else's: the system, a person, or unknown.
  defp own?(nil, _kinds, _events), do: false

  defp own?(mine, kinds, events) do
    Enum.all?(events, &(data(&1)[:via_id] == mine)) and
      Enum.all?(kinds, fn kind -> Enum.any?(events, &(&1.type in @explains[kind])) end)
  end

  # When the change that is told happened; a later renewal or warning does not move it. Of one that came
  # from where the reader does not see, told as new, when it arrived: its later saves say nothing of that.
  defp changed_at(r, %{kinds: [:new | _], hidden?: true} = row, _told, events),
    do: arrived_at(r, events) || row.saved_at

  defp changed_at(_r, %{kinds: [kind | _], saved_at: saved_at}, told, _events) do
    limit = DateTime.add(saved_at, 1)

    told
    |> Enum.filter(&(&1.type in @explains[kind] and not DateTime.after?(&1.at, limit)))
    |> Enum.map(& &1.at)
    |> Enum.max(DateTime, fn -> saved_at end)
  end

  # The last move that brought it in sight. A stored event may be old or purged: every field of it is
  # optional.
  defp arrived_at(%{d: d, actor: actor}, events) do
    seen? = &Context.can_see_area?(d, actor, &1)

    events
    |> Enum.filter(&(&1.type == "ClaimMoved"))
    |> Enum.reduce(nil, fn move, arrived ->
      from = data(move)[:from]
      to = data(move)[:to]

      cond do
        not (is_binary(from) and is_binary(to)) -> arrived
        not seen?.(to) -> nil
        seen?.(from) -> arrived
        true -> move.at
      end
    end)
  end

  defp data(event), do: event.data || %{}

  # ── the answers ────────────────────────────────────────────────────────────

  defp summary(%{since: since}, [], next_since),
    do: Map.put(none(since), :next_since, next_since)

  defp summary(r, changes, next_since) do
    areas =
      changes
      |> Enum.group_by(& &1.area)
      |> Enum.sort()
      |> Enum.map(fn {area, of_area} ->
        counts = Enum.frequencies_by(of_area, &Atom.to_string(hd(&1.kinds)))
        %{area: area, total: length(of_area), changes: counts}
      end)

    top = Enum.take(changes, @top)

    %{
      areas: areas,
      top: r |> items(top, nil) |> Enum.map(&cut/1),
      total: length(changes),
      more: length(changes) - length(top),
      next_since: next_since
    }
  end

  defp detail(%{since: since} = r, area, changes, {until, after_key, limit}) do
    mine = Enum.filter(changes, &(&1.area == area))
    note = "nextSince comes from catch_up without area"

    case after_key && Enum.drop_while(mine, &(Changes.key(&1) <= after_key)) do
      nil when mine == [] ->
        Map.merge(none(since), %{area: area, note: note})

      rest ->
        rest = rest || mine
        page = Enum.take(rest, limit)

        # what the first page saw: the next ones are of the same, whatever is saved meanwhile
        until = until || mine |> Enum.map(& &1.saved_at) |> Enum.max(DateTime)

        next =
          if length(rest) > limit do
            key = Changes.key(List.last(page))
            us = &DateTime.to_unix(&1, :microsecond)
            Page.encode(@tag, {us.(since), us.(until), area, key})
          end

        Context.compact(%{
          area: area,
          changes: items(r, page, until),
          total: length(mine),
          next_cursor: next,
          note: note
        })
    end
  end

  defp none(since),
    do: %{no_changes: true, message: "No changes since #{DateTime.to_iso8601(since)}."}

  # ── each change ────────────────────────────────────────────────────────────

  # The texts and the rest of what is shown are read only now, of what is shown.
  defp items(%{d: d} = r, changes, until) do
    ids = Enum.map(changes, & &1.id)
    now = d.claims.snapshots_at(d.scope, ids, until)
    said = for c <- changes, was = c.from[:changed], do: {c.id, was.at_save}
    before = d.claims.snapshots_of(d.scope, said)

    drafts =
      for change <- changes, claim = now[change.id], visible?(r, claim) do
        was = before[change.id]
        was = if was && visible?(r, was), do: was
        {change, claim, was}
      end

    readable = readable(r, drafts)

    Enum.map(drafts, fn {change, claim, was} ->
      change = open_to(change, readable)
      item({change, claim, was}, reason(r, change), readable)
    end)
  end

  # The claims that a reason, a cause or a merge names and the reader sees, asked once for all of them.
  defp readable(%{d: d} = r, drafts) do
    named =
      Enum.flat_map(drafts, fn {change, claim, _was} ->
        List.wrap(claim.merged_into) ++
          Enum.map(claim.suspicion_causes, & &1.root) ++
          Enum.flat_map(change.disputes, &parties/1) ++
          ids_in(reason(r, change) || "")
      end)

    for facet <- d.claims.facets(d.scope, Enum.uniq(named)),
        visible?(r, facet),
        into: MapSet.new(),
        do: facet.id
  end

  defp parties(dispute), do: Enum.reject([dispute.claim, dispute.against], &is_nil/1)

  # what was said of a dispute with a claim the reader does not see speaks of it
  defp open_to(change, readable) do
    disputes = Enum.filter(change.disputes, &Enum.all?(parties(&1), fn id -> id in readable end))
    %{change | disputes: disputes}
  end

  defp ids_in(text), do: ~r/claim_[A-Za-z0-9_-]+/ |> Regex.scan(text) |> List.flatten()

  defp scrub(nil, _readable), do: nil

  defp scrub(text, readable),
    do:
      Regex.replace(~r/claim_[A-Za-z0-9_-]+/, text, fn id ->
        if MapSet.member?(readable, id), do: id, else: @hidden
      end)

  defp item({%{kinds: [kind | also]} = change, claim, was}, reason, readable) do
    causes = if :in_doubt in change.kinds, do: causes(claim, readable)

    Context.compact(%{
      id: change.id,
      area: change.area,
      type: claim.type,
      change: kind,
      also: if(also != [], do: also),
      at: change.at,
      text: claim.text,
      text_before: was && was.text,
      moved_from: change.from[:moved] && change.from[:moved].area,
      merged_into:
        if(kind == :archived && MapSet.member?(readable, claim.merged_into),
          do: claim.merged_into
        ),
      reason: scrub(reason, readable),
      causes: causes
    })
  end

  # as `history`: a cause whose root the reader does not see is not there
  defp causes(claim, readable) do
    causes =
      for cause <- claim.suspicion_causes, MapSet.member?(readable, cause.root) do
        %{claim: cause.root, origin: cause.origin}
      end

    if causes != [], do: causes
  end

  # Why, from the most important of its kinds that says it, and only when the last event that could have
  # made that kind does: an older one does not explain it. Nothing of one that came from where the reader
  # does not see.
  defp reason(_r, %{hidden?: true}), do: nil
  defp reason(r, change), do: Enum.find_value(change.kinds, &reason(&1, r, change))

  # a merge says no reason
  defp reason(:archived, _r, change) do
    case last(change, ~w(ClaimArchived ClaimsMerged)) do
      %{type: "ClaimArchived"} = event -> said(change, event, data(event)[:dispute])
      _ -> nil
    end
  end

  defp reason(:disputed, _r, change) do
    Enum.find_value(change.disputes, fn dispute -> dispute.open && List.first(dispute.reasons) end)
  end

  # of the last move, when it is the one that left it where it is
  defp reason(:moved, %{d: d, actor: actor}, %{now: now} = change) do
    with %{} = move <- last(change, ~w(ClaimMoved)),
         %{from: from, to: to} <- data(move),
         true <- is_binary(from) and to == now.area and Context.can_see_area?(d, actor, from) do
      said(change, move, nil)
    else
      _ -> nil
    end
  end

  defp reason(:valid_again, _r, change) do
    case last(change, ~w(ClaimRenewed ClaimArchiveUndone SuspicionCleared DisputeResolved)) do
      %{type: "ClaimArchiveUndone"} = event -> said(change, event, nil)
      %{type: "DisputeResolved", stream: "dispute:" <> id} = event -> said(change, event, id)
      _ -> nil
    end
  end

  defp reason(_kind, _r, _change), do: nil

  defp last(change, types),
    do: change.events |> Enum.reverse() |> Enum.find(&(&1.type in types))

  # What was said of a dispute is said to who sees all it is between: `open_to/2` left only those.
  defp said(change, event, dispute) do
    reason = data(event)[:reason]

    if is_binary(reason) and (dispute == nil or Enum.any?(change.disputes, &(&1.id == dispute))),
      do: reason
  end

  # Long texts are cut in the summary, saying so; in code points, so that it bounds what is sent.
  defp cut(item), do: Enum.reduce([:text, :text_before, :reason], item, &cut/2)

  defp cut(key, item) do
    points = String.codepoints(item[key] || "")

    if length(points) > @cut,
      do: Map.merge(item, %{key => Enum.join(Enum.take(points, @cut)) <> "…", :cut => true}),
      else: item
  end
end

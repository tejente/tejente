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
  # being saved.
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
  @doubted [:disputed, :suspect, :expired]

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
    rows =
      for row <- d.claims.changes(d.scope, since, until),
          visible?(r, row) and visible?(r, row.now),
          row = from(r, row),
          row.kinds != [],
          do: row

    {events, disputes} = read_events(r, rows)
    mine = Scope.caller(d.scope)[:api_key_id]
    seen = seen_areas(r, events)

    for row <- rows,
        events = Map.get(events, row.id, []),
        row = legacy(r, row, events),
        row.kinds != [],
        not own?(mine, row.kinds, events) do
      told = Enum.filter(events, &MapSet.member?(seen, &1.area))

      Map.merge(row, %{
        at: changed_at(row, told),
        events: told,
        disputes: Map.get(disputes, row.id, [])
      })
    end
    |> Enum.sort_by(&Changes.key/1)
  end

  defp visible?(%{d: d, actor: actor}, %{area: area, visibility: visibility}),
    do: Context.can_see?(d, actor, %{area: area, context: [], visibility: visibility})

  # What it is compared with. One that came from where the reader does not see is new to them, and nothing
  # of what it was is told. One with no save of that date is new only when it was born since then; an
  # older one is left to what its events say (`legacy/3`).
  defp from(r, row) do
    change = %{
      id: row.id,
      area: row.now.area,
      type: row.now.type,
      now: row.now,
      saved_at: row.at,
      at: row.at,
      before: row.before,
      hidden?: false,
      legacy?: false,
      kinds: []
    }

    cond do
      row.before && visible?(r, row.before) ->
        %{change | kinds: Changes.kinds(row.before, row.now)}

      row.before ->
        %{change | before: nil, hidden?: true, kinds: Changes.kinds(nil, row.now)}

      born?(row.first, r.since) ->
        %{change | kinds: Changes.kinds(nil, row.now)}

      true ->
        %{change | legacy?: true, kinds: [:unknown]}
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
    types = MapSet.new(events, & &1.type)
    any? = fn wanted -> Enum.any?(wanted, &(&1 in types)) end

    moved_from = Enum.find_value(events, &(&1.type == "ClaimMoved" && data(&1)[:from]))

    before = %{
      state: state_before(now.state, any?),
      area: moved_from || now.area,
      same_text?: not any?.(~w(VersionApproved))
    }

    if moved_from && not Context.can_see_area?(r.d, r.actor, moved_from),
      do: %{row | hidden?: true, kinds: Changes.kinds(nil, now)},
      else: %{row | before: before, kinds: Changes.kinds(before, now)}
  end

  defp state_before(:archived, any?),
    do: if(any?.(@explains.archived), do: :active, else: :archived)

  defp state_before(state, any?) when state in @doubted,
    do: if(any?.(~w(DisputeOpened ClaimMarkedSuspect ClaimExpired)), do: :active, else: state)

  defp state_before(:active, any?) do
    cond do
      any?.(~w(ClaimArchiveUndone)) -> :archived
      any?.(~w(SuspicionCleared DisputeResolved)) -> :suspect
      true -> :active
    end
  end

  defp state_before(state, _any?), do: state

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

  # When the change that is told happened; a later renewal or warning does not move it.
  defp changed_at(%{kinds: [kind | _], saved_at: saved_at}, events) do
    limit = DateTime.add(saved_at, 1)

    events
    |> Enum.filter(&(&1.type in @explains[kind] and not DateTime.after?(&1.at, limit)))
    |> Enum.map(& &1.at)
    |> Enum.max(DateTime, fn -> saved_at end)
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
  defp items(%{d: d, since: since} = r, changes, until) do
    ids = Enum.map(changes, & &1.id)
    now = d.claims.snapshots_at(d.scope, ids, until)
    said = for c <- changes, :changed in c.kinds, do: c.id
    before = d.claims.snapshots_at(d.scope, said, since)

    drafts =
      for change <- changes, claim = now[change.id], visible?(r, claim) do
        was = before[change.id]
        was = if was && !change.hidden? && visible?(r, was), do: was
        {change, claim, was}
      end

    readable = readable(r, drafts)

    Enum.map(drafts, fn {change, claim, was} ->
      item({open_to(change, readable), claim, was}, readable)
    end)
  end

  # The claims that a reason, a cause or a merge names and the reader sees, asked once for all of them.
  defp readable(%{d: d} = r, drafts) do
    named =
      Enum.flat_map(drafts, fn {change, claim, _was} ->
        List.wrap(claim.merged_into) ++
          Enum.map(claim.suspicion_causes, & &1.root) ++
          Enum.flat_map(change.disputes, &parties/1) ++
          ids_in(reason(change) || "")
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

  defp item({%{kinds: [kind | also]} = change, claim, was}, readable) do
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
      moved_from: if(:moved in change.kinds, do: change.before.area),
      merged_into:
        if(kind == :archived && MapSet.member?(readable, claim.merged_into),
          do: claim.merged_into
        ),
      reason: scrub(reason(change), readable),
      causes: causes
    })
  end

  defp causes(claim, readable) do
    for cause <- claim.suspicion_causes do
      root = if MapSet.member?(readable, cause.root), do: cause.root
      Context.compact(%{claim: root, origin: cause.origin})
    end
  end

  # Why, from the most important of its kinds that says it. Nothing of one that came from where the reader
  # does not see.
  defp reason(%{hidden?: true}), do: nil
  defp reason(change), do: Enum.find_value(change.kinds, &reason(&1, change))

  defp reason(:archived, change), do: said(change, ~w(ClaimArchived))

  defp reason(:disputed, change) do
    Enum.find_value(change.disputes, fn dispute -> dispute.open && List.first(dispute.reasons) end)
  end

  defp reason(:moved, change),
    do: said(change, ~w(ClaimMoved), &(&1[:from] == change.before.area))

  defp reason(:valid_again, change), do: said(change, ~w(ClaimArchiveUndone DisputeResolved))
  defp reason(_kind, _change), do: nil

  defp said(change, types, about? \\ fn _data -> true end) do
    change.events
    |> Enum.reverse()
    |> Enum.find_value(&(&1.type in types and about?.(data(&1)) and data(&1)[:reason]))
    |> case do
      reason when is_binary(reason) -> reason
      _ -> nil
    end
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

defmodule Tejente.Knowledge.Shared.Application.ReviewQueue do
  @moduledoc """
  What the actor has pending to decide: proposals, open disputes, open gaps and
  the gaps the use predicted for their areas (ADR-038) of the areas where they
  can decide (ADR-025). Served by `explore` mode
  `:to_review`.

  `access` are the pending access requests of the areas where the actor decides (ADR-069), oldest first: who,
  through which agent, what for, at which level and until when; decided with `decide` by their `areq_` ids.
  The list, its total and its cursor are there only when there are requests (or `list` asks for them).

  Returns `%{proposals, disputes, gaps, predicted, skill_versions, totals}`: proposals riskiest
  import first, disputes closest deadline first, gaps and predicted gaps most asked
  for first (distinct roles, then askers), each list cut at `limit`; `totals` counts before
  the cut. A predicted gap carries the area that makes it decidable, so the owner
  can close it in one step.

  Paging (RQ2–RQ4): with `list` (`:proposals`, `:disputes`, `:gaps` or `:predicted`) and `cursor`
  the answer carries only that list, one page of `limit`. Every list that has more than it shows
  names where to resume in `next_cursor`. The cursor holds the sort key of the last item shown, so
  items decided between two pages do not break it; predicted gaps have no sort key and resume by id.

  `skill_versions` are the versions of skills waiting for approval in the areas where the actor may approve
  (ADR-058, SK12), oldest first: they are decided with `decide` like a proposal.

  `gaps` and `predicted` also carry, for who decides them, what `report_gap` was told about each (GA11):
  `contexts`, the last 5 of them, without who asked, leaving out one with data the area does not keep and saying
  so in `contexts_left_out`; and `may_know`, the members named as maybe knowing the answer.

  `pointers` are the proposed pointers of those areas and `pointer_revisions` the proposals to change the instructions
  of an active one (ADR-061, PT13), oldest first, each with the instructions the owner decides on; only those whose
  area and destination the actor sees. They are decided with `decide` by their `pointer_…` and `ptrr_…` ids.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Pointers.Domain.PointerRevision
  alias Tejente.Knowledge.Shared.Application.{Answers, Cascade, Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.IsoDuration

  @gap_events ~w(GapRegistered GapRepeated GapPromoted GapReopened)
  # events read of each gap, the newest first; the contexts shown, their length and the people named
  @noted 20
  @contexts 5
  @max_context 2000
  @may_know 10

  # Later than any deadline: `list_due` then returns every open dispute.
  @forever ~U[9999-12-31 00:00:00Z]

  @doc "Review order for an import: highest risk first, then batch."
  def review_order(claims),
    do: Enum.sort_by(claims, &{-risk(&1), batch(&1)})

  defp risk(c), do: (c.import && c.import[:risk]) || 0
  defp batch(c), do: (c.import && c.import[:batch]) || 0

  @lists ~w(proposals disputes gaps predicted skill_versions pointers pointer_revisions access)a

  def lists, do: @lists

  def build(%Deps{} = d, actor, areas, limit, opts \\ %{}) do
    {list, from} = resume!(opts[:list], opts[:cursor])
    at = {list, from, limit}

    # The lists, and then what their page names, share a transaction each (PF41). The claims that may answer
    # the gaps are searched by their vectors in between, each statement on its own: in a large network they
    # take seconds, and a group has the time of one query.
    listed = Deps.reading(d, fn -> lists(d, actor, areas, at) end)

    asked = shown(listed.pages[:gaps]) ++ shown(listed.pages[:predicted])
    answers = answers(d, actor, asked)

    Deps.reading(d, fn -> views(d, actor, listed, answers, list) end)
  end

  # What waits in the areas and the page of each list, with the areas the totals count.
  defp lists(d, actor, areas, {list, from, limit}) do
    approves = may(d, actor, areas, "approve")
    closes = may(d, actor, areas, "close_gap")

    pending = open_proposals(d, actor, approves)
    open = open_disputes(d, actor, approves)
    asked = open_gaps(d, closes, [:open])

    # What the use predicted for these areas: a suggestion the owner decides on with the
    # same door as an open gap, most asked first. Only assigned ones have an owner (ADR-038).
    predicted = open_gaps(d, closes, [:predicted])

    waiting =
      for v <- d.skills.list_versions(d.scope, %{areas: approves, states: [:pending]}),
          Context.can_see_area?(d, actor, v.area),
          do: v

    waiting_pointers = waiting_pointers(d, actor, approves)
    waiting_revisions = waiting_revisions(d, actor, approves)
    waiting_access = waiting_access(d, actor, approves)

    pages = [
      proposals: page(:proposals, pending, &{-risk(&1), batch(&1), &1.id}, list, from, limit),
      disputes:
        page(
          :disputes,
          open,
          fn {x, _claim} -> {iso(x.escalates_at), x.id} end,
          list,
          from,
          limit
        ),
      gaps: page(:gaps, asked, &gap_key/1, list, from, limit),
      predicted: page(:predicted, predicted, &gap_key/1, list, from, limit),
      skill_versions:
        page(:skill_versions, waiting, &{iso(&1.published_at), &1.id}, list, from, limit),
      pointers:
        page(:pointers, waiting_pointers, &{iso(&1.created_at), &1.id}, list, from, limit),
      pointer_revisions:
        page(
          :pointer_revisions,
          waiting_revisions,
          &{iso(&1.created_at), &1.id},
          list,
          from,
          limit
        ),
      access: page(:access, waiting_access, &{iso(&1.created_at), &1.id}, list, from, limit)
    ]

    totals = %{
      proposals: length(pending),
      disputes: length(open),
      gaps: length(asked),
      predicted: length(predicted),
      skill_versions: length(waiting),
      pointers: length(waiting_pointers),
      pointer_revisions: length(waiting_revisions)
    }

    %{pages: pages, totals: totals, access: waiting_access}
  end

  # The page of each list as the review shows it.
  defp views(d, actor, %{pages: pages} = listed, answers, list) do
    more = for {name, {_shown, next}} <- pages, next, into: %{}, do: {name, next}

    asked_page = shown(pages[:gaps])
    predicted_page = shown(pages[:predicted])
    notes = notes(d, asked_page ++ predicted_page)
    gap_views = fn gaps -> Enum.map(gaps, &noted(d, gap(d, &1, answers[&1.id]), notes[&1.id])) end
    versions = shown(pages[:skill_versions])
    skills = by_id(d.skills.get_many(d.scope, ids_of(versions, & &1.skill_id)))
    pointer_page = shown(pages[:pointers])
    first_revisions = revisions_by_pointer(d, Enum.map(pointer_page, & &1.id))

    result = %{
      proposals: pages[:proposals] |> shown() |> proposals(d, actor),
      disputes: dispute_views(d, actor, shown(pages[:disputes])),
      gaps: gap_views.(asked_page),
      predicted: gap_views.(predicted_page),
      skill_versions: Enum.map(versions, &skill_version(&1, skills[&1.skill_id])),
      pointers: Enum.map(pointer_page, &pointer(&1, Map.get(first_revisions, &1.id, []))),
      pointer_revisions: pointer_revision_views(d, shown(pages[:pointer_revisions])),
      totals: listed.totals
    }

    result = with_access(result, listed.access, pages[:access], list)

    if map_size(more) == 0, do: result, else: Map.put(result, :next_cursor, more)
  end

  @doc "The proposals waiting in `areas` that the actor sees, area by area."
  def open_proposals(d, actor, areas),
    do: for(c <- claims_of(d, areas, [:proposed]), Context.can_see?(d, actor, c), do: c)

  @doc "The claims of `areas` in any of `states`, area by area, with one read."
  def claims_of(d, areas, states, filter \\ %{}) do
    filter = Map.merge(filter, %{areas: areas, states: states})
    d.claims.list(d.scope, filter) |> area_by_area(areas)
  end

  # in the order of `areas`, and within each in the order they came
  defp area_by_area(items, areas) do
    grouped = Enum.group_by(items, & &1.area)
    Enum.flat_map(areas, &Map.get(grouped, &1, []))
  end

  @doc "`{dispute, claim}` of the open disputes about claims of `areas` that the actor sees."
  def open_disputes(d, actor, areas) do
    due = d.disputes.list_due(d.scope, @forever)
    disputed = d.claims.get_many(d.scope, due |> Enum.map(& &1.claim) |> Enum.uniq())
    claims = Map.new(disputed, &{&1.id, &1})

    for x <- due,
        claim = claims[x.claim],
        claim.area in areas,
        Context.can_see?(d, actor, claim),
        do: {x, claim}
  end

  @doc "The gaps of `areas` in any of `states`, area by area; without their vectors when `opts` says so."
  def open_gaps(d, areas, states, opts \\ %{}) do
    filter = opts |> Map.take([:vector]) |> Map.merge(%{states: states, areas: areas})
    d.gaps.list(d.scope, filter) |> area_by_area(areas)
  end

  @expiring_states [:active, :suspect, :expired]
  # claims read at once while looking for the next one to warn: the first page, doubled up to the most
  @expiry_page 5
  @expiry_most 500

  @doc "The claims of `areas` that expired, or expire within the network's warning, that the actor sees."
  def expiring_claims(d, actor, areas, now) do
    ended = claims_of(d, areas, @expiring_states, %{ended_by: horizon(d, now)})
    expiring_of(d, actor, areas, now, ended)
  end

  @doc "Those of `claims` that `expiring_claims/4` would list."
  def expiring_of(d, actor, areas, now, claims) do
    horizon = horizon(d, now)

    for c <- claims,
        c.area in areas and c.state in @expiring_states,
        c.kind == :claim and expiring?(c, horizon) and Context.can_see?(d, actor, c),
        do: c
  end

  @doc """
  The next instant at which a claim of `areas` that the actor sees enters the warning, or nil (PF24).

  The claims not yet warned are read by end. The first to end is not always the first to warn: a warning in
  months is as long as the months it spans. So once one is found, the search goes on only through the ends that
  could still warn earlier, worked out from the calendar, and jumps over the rest, however many end there.
  Claims the actor does not see that end before the first one seen are all read, in pages that double.
  """
  def next_expiring(d, actor, areas, now),
    do: next_to_warn(d, actor, areas, horizon(d, now), @expiry_page, nil)

  defp next_to_warn(d, actor, areas, from, size, best) do
    page = d.claims.list_by_expiry(d.scope, areas, [:active, :suspect], from, size)
    larger = min(size * 2, @expiry_most)

    found =
      Enum.reduce_while(page, {:all, best}, fn {c, _cursor}, {_, best} ->
        if can_warn_before?(d, c.valid_until, best),
          do: {:cont, {:all, earlier(best, warned_at(d, actor, c))}},
          else: {:halt, {{:past, c.valid_until}, best}}
      end)

    case found do
      {:all, best} when length(page) == size ->
        next_to_warn(d, actor, areas, elem(List.last(page), 1), larger, best)

      {:all, best} ->
        best

      {{:past, until}, best} ->
        case next_end_to_read(d, until, best) do
          nil -> best
          from -> next_to_warn(d, actor, areas, from, size, best)
        end
    end
  end

  defp can_warn_before?(_d, _until, nil), do: true

  defp can_warn_before?(d, until, best),
    do: DateTime.compare(warns_at(d, until), best) == :lt

  # Just before the first later day with an end that warns before `best`, or nil. The warning depends on the
  # date of the end and keeps its time, so if any end of a day does, its first instant does. An end further
  # than the longest warning from `best` cannot.
  defp next_end_to_read(d, past, best) do
    longest = IsoDuration.longest_days(IsoDuration.new!(d.config.expiry_warning))
    first = past |> DateTime.to_date() |> Date.add(1)
    last = best |> DateTime.to_date() |> Date.add(longest + 1)

    first
    |> Date.range(last, 1)
    |> Stream.map(&DateTime.new!(&1, ~T[00:00:00.000000], "Etc/UTC"))
    |> Enum.find(&can_warn_before?(d, &1, best))
    |> then(&(&1 && DateTime.add(&1, -1, :microsecond)))
  end

  defp warned_at(d, actor, c) do
    if c.kind == :claim and Context.can_see?(d, actor, c), do: warns_at(d, c.valid_until)
  end

  defp warns_at(d, until),
    do: DateTime.add(until, -warning_span(d, until), :microsecond)

  defp earlier(nil, at), do: at
  defp earlier(best, nil), do: best
  defp earlier(best, at), do: Enum.min([best, at], DateTime)

  defp horizon(d, now), do: IsoDuration.add(now, IsoDuration.new!(d.config.expiry_warning))

  defp warning_span(d, until) do
    warning = IsoDuration.new!(d.config.expiry_warning)
    DateTime.diff(IsoDuration.add(until, warning), until, :microsecond)
  end

  defp expiring?(%{state: :expired}, _horizon), do: true
  defp expiring?(%{valid_until: nil}, _horizon), do: false
  defp expiring?(c, horizon), do: DateTime.compare(c.valid_until, horizon) != :gt

  @doc """
  Since when a claim near its end waits: since it entered the warning (or since it expired), never since
  before its first event (`event`, nil when unknown).
  """
  def expiry_since(_d, %{valid_until: nil}, _event), do: nil

  def expiry_since(_d, %{state: :expired, valid_until: until}, event), do: later(until, event)

  def expiry_since(d, %{valid_until: until}, event),
    do: later(DateTime.add(until, -warning_span(d, until), :microsecond), event)

  defp later(since, nil), do: since
  defp later(since, %{at: at}), do: if(DateTime.compare(at, since) == :gt, do: at, else: since)

  defp shown({items, _next}), do: items

  # Networks without requests answer as before (ADR-069).
  defp with_access(result, [], _page, list) when list != :access, do: result

  defp with_access(result, waiting, page, _list) do
    result
    |> Map.put(:access, page |> shown() |> Enum.map(&access_view/1))
    |> put_in([:totals, :access], length(waiting))
  end

  @doc "A pending access request as its decider sees it."
  def access_view(r),
    do:
      Context.compact(%{
        id: r.id,
        area: r.area,
        requester: r.requester,
        agent: r.agent && r.agent.name,
        reason: r.reason,
        level: r.level,
        until: r.until,
        requested_at: r.created_at
      })

  @doc "The pending access requests of `areas`, never the actor's own."
  def waiting_access(_d, _actor, []), do: []

  def waiting_access(d, actor, areas) do
    for r <- d.access_requests.list_requests(d.scope, %{areas: areas, states: [:pending]}),
        r.requester != actor.id,
        do: r
  end

  # Without `list` or `cursor`: the first page of every list, as always.
  defp resume!(nil, nil), do: {nil, nil}

  defp resume!(list, cursor) do
    list = list || :proposals

    if list not in @lists,
      do:
        Context.fail!(
          :invalid_input,
          "list is proposals, disputes, gaps, predicted, skill_versions, pointers, pointer_revisions or access"
        )

    {list, cursor && Page.cursor!(list, cursor)}
  end

  # Sorted by a total key; the page is what sorts after the key of the last item seen.
  defp page(name, items, key, list, from, limit) do
    sorted = Enum.sort_by(items, key)

    if list && list != name do
      {[], nil}
    else
      cut(name, Enum.filter(sorted, &(is_nil(from) or key.(&1) > from)), key, limit)
    end
  end

  defp cut(name, rest, key, limit) do
    {shown, more} = Enum.split(rest, limit)
    {shown, if(more != [], do: Page.encode(name, key.(List.last(shown))))}
  end

  # What the use asks for most first (GP3): the most distinct roles, then the most askers.
  defp gap_key(g), do: {-length(g.roles), -g.count, g.id}

  defp iso(%DateTime{} = at), do: DateTime.to_iso8601(at)

  @doc "The areas among `areas` where the actor may take `action`."
  def may(d, actor, areas, action),
    do: for(a <- areas, d.access.can_decide?(d.scope, actor, a.id, action), do: a.id)

  @doc "The claim `id` when the actor can see it."
  def visible(d, actor, id) do
    c = d.claims.get(d.scope, id)
    if c && Context.can_see?(d, actor, c), do: c
  end

  @doc "`visible/3` of each of `ids` (nils skipped), by id, with one read."
  def visible_all(d, actor, ids) do
    ids = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()

    for c <- d.claims.get_many(d.scope, ids),
        Context.can_see?(d, actor, c),
        into: %{},
        do: {c.id, c}
  end

  @doc "The suggested links of one proposal, as the review queue shows them (IN16)."
  def links_of(%Deps{} = d, actor, %{state: :proposed} = c) do
    key = {c.import && c.import[:job], c.import && c.import[:ref]}
    links = import_links([c.import && c.import[:job]], d, actor)
    Map.get(links, key, []) ++ network_links(d, c, &visible(d, actor, &1))
  end

  def links_of(_d, _actor, _claim), do: []

  @doc "Proposals as the review shows them: current text, suggested links, the gap they close."
  def proposal_views(d, actor, claims), do: proposals(claims, d, actor)

  @doc "`{dispute, claim}` pairs as the review shows them."
  def dispute_views(d, actor, pairs) do
    seen = visible_all(d, actor, Enum.map(pairs, fn {x, _claim} -> x.against end))
    for {x, claim} <- pairs, do: dispute(x, claim, &seen[&1])
  end

  @doc "Gaps as the review shows them, each with the claim that may answer it."
  def gap_views(d, actor, gaps) do
    answers = answers(d, actor, gaps)
    Enum.map(gaps, &gap(d, &1, answers[&1.id]))
  end

  # Each import is read once for all its proposals on the page, and what they point at all together.
  defp proposals(claims, d, actor) do
    links =
      claims
      |> Enum.map(&(&1.import && &1.import[:job]))
      |> Enum.uniq()
      |> import_links(d, actor)

    pointed =
      for c <- claims, l <- c.pending_links || [], do: Claim.pending_link(l).to

    seen = visible_all(d, actor, Enum.map(claims, & &1.about) ++ pointed)
    gaps = by_id(d.gaps.get_many(d.scope, ids_of(claims, &(&1.import && &1.import[:gap]))))

    Enum.map(claims, &proposal(d, &1, seen, links, gaps))
  end

  # A map `{job, ref}` → the links that leave that proposal: the other end, why, and whether
  # approving would pass a doubt on (IN16). A link to a claim nobody can see, or one that was
  # rejected, is not shown.
  defp import_links(job_ids, d, actor) do
    job_ids
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&d.imports.get(d.scope, &1))
    |> Enum.filter(&(&1 && (&1.links || []) != []))
    |> Enum.reduce(%{}, &Map.merge(&2, job_links(d, &1, actor)))
  end

  defp job_links(d, job, actor) do
    ends =
      d.claims.list(d.scope, %{
        source_location: job.location,
        states: [:proposed, :active, :suspect, :disputed, :expired, :historical]
      })
      |> Enum.filter(&(&1.import && &1.import[:job] == job.id && &1.import[:ref]))
      |> Map.new(&{&1.import[:ref], &1})

    job.links
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {from, mine} ->
      shown =
        for l <- mine, to = ends[l.to], Context.can_see?(d, actor, to), do: link_view(d, l, to)

      {{job.id, from}, shown}
    end)
  end

  # What the proposal itself carries: a link to a claim of the network suggested by an ingest, or
  # named by hand (`link_to`, a bare id: `depends_on`, with no reason).
  defp network_links(d, c, visible) do
    for l <- c.pending_links || [],
        link = Claim.pending_link(l),
        to = visible.(link.to),
        do: link_view(d, link, to)
  end

  defp link_view(d, l, to) do
    %{
      to: to.id,
      text: to.text,
      type: l.type,
      confidence: l[:confidence],
      reason: l[:reason],
      inherits_doubt: Cascade.causes_of(d, to, d.scope) != []
    }
  end

  defp proposal(d, c, seen, links, gaps) do
    current = c.about && seen[c.about]
    import = c.import || %{}
    gap = gaps[import[:gap]]

    %{
      id: c.id,
      area: c.area,
      kind: c.kind,
      type: c.type,
      text: c.text,
      excerpt: c.source[:excerpt],
      location: c.source.location,
      author: c.author,
      about: c.about,
      current_text: current && current.text,
      moves_from: moves_from(c, current),
      source_excerpt: c.source[:excerpt],
      questions: import[:questions] || [],
      links: Map.get(links, {import[:job], import[:ref]}, []) ++ network_links(d, c, &seen[&1]),
      gap: gap && %{id: gap.id, question: gap.question},
      import: c.import
    }
  end

  # Where a claim asked to move comes from (request 11).
  defp moves_from(%{kind: :move}, current), do: current && current.area
  defp moves_from(_proposal, _current), do: nil

  # A skill version waiting for its owner: what the review needs to decide, and the id `decide` takes.
  defp skill_version(v, skill) do
    %{
      id: v.id,
      skill_id: v.skill_id,
      name: skill && skill.name,
      area: v.area,
      version: v.version,
      notes: v.notes,
      published_by: v.publisher,
      published_at: v.published_at,
      sha256: v.package.sha256,
      size: v.package.size,
      package_name: v.package.name
    }
  end

  # Proposed pointers of the areas the actor approves in, whose destination they also see (PT9).
  defp waiting_pointers(d, actor, areas) do
    proposed = d.pointers.list(d.scope, %{areas: areas, states: [:proposed]})
    destinations = destinations(d, proposed)

    for p <- proposed, destination_visible?(d, actor, p, destinations), do: p
  end

  # Pending changes of the instructions of an active pointer (the first revision travels with its pointer).
  defp waiting_revisions(d, actor, areas) do
    pending = d.pointers.list_revisions(d.scope, %{areas: areas, states: [:pending]})
    pointers = by_id(d.pointers.get_many(d.scope, ids_of(pending, & &1.pointer_id)))
    destinations = destinations(d, Map.values(pointers))

    for r <- pending,
        p = Map.fetch!(pointers, r.pointer_id),
        p.state == :active,
        destination_visible?(d, actor, p, destinations),
        do: r
  end

  defp destinations(d, pointers),
    do: by_id(d.entities.get_many(d.scope, ids_of(pointers, & &1.destination)))

  defp destination_visible?(d, actor, pointer, destinations) do
    case destinations[pointer.destination] do
      nil -> false
      entity -> Context.can_see_area?(d, actor, entity.area)
    end
  end

  defp ids_of(items, id), do: items |> Enum.map(id) |> Enum.reject(&is_nil/1) |> Enum.uniq()
  defp by_id(items), do: Map.new(items, &{&1.id, &1})

  defp revisions_by_pointer(d, ids),
    do: d.pointers.revisions_of(d.scope, ids) |> Enum.group_by(& &1.pointer_id)

  # A proposed pointer waiting for its owner: what it is and the instructions it brings.
  defp pointer(p, revisions) do
    first = PointerRevision.pending(revisions)

    Context.compact(%{
      id: p.id,
      area: p.area,
      name: p.name,
      description: p.description,
      destination: p.destination,
      author: p.proposer,
      created_at: p.created_at,
      instructions: first && PointerRevision.view(first)
    })
  end

  # A change of instructions waiting for its owner: the proposal, and what rules now to compare.
  defp pointer_revision_views(d, pending) do
    ids = ids_of(pending, & &1.pointer_id)
    pointers = by_id(d.pointers.get_many(d.scope, ids))
    revisions = revisions_by_pointer(d, ids)

    Enum.map(pending, fn r ->
      pointer_revision(
        r,
        Map.fetch!(pointers, r.pointer_id),
        Map.get(revisions, r.pointer_id, [])
      )
    end)
  end

  defp pointer_revision(r, p, revisions) do
    current = PointerRevision.current(revisions)

    Context.compact(%{
      id: r.id,
      pointer_id: p.id,
      area: r.area,
      name: p.name,
      author: r.author,
      created_at: r.created_at,
      changed:
        PointerRevision.diff(
          PointerRevision.instructions(current),
          PointerRevision.instructions(r)
        ),
      instructions: PointerRevision.view(r),
      current: current && PointerRevision.view(current)
    })
  end

  defp dispute(x, claim, visible) do
    against = x.against && visible.(x.against)

    %{
      id: x.id,
      area: claim.area,
      type: x.type,
      claim: x.claim,
      text: claim.text,
      against: x.against,
      against_text: against && against.text,
      reasons: x.reasons,
      escalates_at: x.escalates_at
    }
  end

  # The claim that may answer each gap, by gap id, all looked for at once.
  defp answers(d, actor, gaps) do
    model = d.embedder.model(d.scope)
    asked = Enum.filter(gaps, &(&1.vector_model == model))
    claims = Answers.answering_claims(d, actor, Enum.map(asked, & &1.vector))
    asked |> Enum.map(& &1.id) |> Enum.zip(claims) |> Map.new()
  end

  defp gap(_d, g, answer) do
    Context.compact(%{
      id: g.id,
      kind: g.kind,
      area: g.area,
      question: g.question,
      count: g.count,
      roles: length(g.roles),
      origin: Tejente.Knowledge.Gaps.Domain.Gap.origin(g),
      possible_evidence: g.possible_evidence,
      possible_answer: answer && %{claim_id: answer.id, text: answer.text}
    })
  end

  # What was said when each gap of the page was reported, in one read of the events.
  defp notes(_d, []), do: %{}

  defp notes(d, gaps) do
    streams = Enum.map(gaps, &"gap:#{&1.id}")

    d.events.notes_of(d.scope, streams, @gap_events, [:context, :may_know], @noted)
    |> Enum.group_by(fn %{stream: "gap:" <> id} -> id end)
  end

  defp noted(_d, view, nil), do: view

  # Stored events may be old or incomplete: every field is optional.
  defp noted(d, view, events) do
    forbidden =
      case d.areas.get(d.scope, view[:area]) do
        nil -> []
        area -> area.policy.forbidden_data
      end

    {contexts, left_out} = contexts(d, events, forbidden)

    view
    |> put_some(:contexts, contexts)
    |> put_some(:contexts_left_out, left_out(left_out))
    |> put_some(:may_know, named(d, events))
  end

  # The newest first. What the area does not keep is counted only among those passed over to find them.
  defp contexts(d, events, forbidden) do
    events
    |> Enum.map(& &1.data[:context])
    |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
    |> Enum.uniq()
    |> Enum.reduce_while({[], 0}, fn
      _text, {kept, out} when length(kept) == @contexts ->
        {:halt, {kept, out}}

      text, {kept, out} ->
        if d.forbidden.detect(text, forbidden) == [],
          do: {:cont, {kept ++ [clip(text)], out}},
          else: {:cont, {kept, out + 1}}
    end)
  end

  defp clip(text) do
    case String.codepoints(text) do
      points when length(points) <= @max_context -> text
      points -> (points |> Enum.take(@max_context) |> Enum.join()) <> "…"
    end
  end

  defp left_out(0), do: nil

  defp left_out(n) do
    contexts = if n == 1, do: "1 context", else: "#{n} contexts"
    "#{contexts} left out: with data this area does not keep"
  end

  # Who is still a member.
  defp named(d, events) do
    events
    |> Enum.flat_map(&List.wrap(&1.data[:may_know]))
    |> Enum.uniq()
    |> Enum.filter(&(is_binary(&1) and Context.resolve(d, &1) != nil))
    |> Enum.take(@may_know)
  end

  defp put_some(view, _key, value) when value in [nil, []], do: view
  defp put_some(view, key, value), do: Map.put(view, key, value)
end

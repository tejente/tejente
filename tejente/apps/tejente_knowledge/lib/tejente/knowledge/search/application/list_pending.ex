defmodule Tejente.Knowledge.Search.Application.ListPending do
  @moduledoc """
  list_pending (DQ1–DQ3, web): everything waiting for the actor's decision as one list, for the
  Decidir screen: proposals, open disputes, open and predicted gaps and the claims that expired or
  are about to. MCP agents keep reading `explore to_review`, which shares its views and its rule of
  who decides what (`ReviewQueue`).

  The pending access requests of those areas are items of type `:access` (ADR-069), counted under `access`
  only when there are any.

  `cmd`: `kind` (`:proposals`, `:disputes`, `:gaps`, `:expiry`, `:access`), `area`, `origin` (`:agent`,
  `:person`, `:network`), `window` (`:in_2d`, `:in_7d`: the deadline is that close; `:waiting_7d`),
  `text` (words, ignoring case and accents), `names` (`%{actor_id => name}`, so the words also find
  who brought an item), `sort` (`:impact`, `:deadline`, `:age`), `limit` (1–20, default 20),
  `cursor` and `count_only`.

  Returns `{:ok, %{items, total, counts, areas, next_cursor}}`: `total` counts what matches the
  filters, `counts` everything pending by type, `areas` those the actor decides something in.

  An item has `id`, `type` (`:new`, `:change`, `:move`, `:dispute`, `:gap`, `:predicted`,
  `:expiry`, `:access`), `area`, `text`, `current_text`, `who` (actor id), `via` (agent key name), `origin`,
  `reasons`, `source`, `at`, `escalates_at`, `valid_until`, `dependents`, `bulk?` (may go in a batch
  approval, DQ4) and `view`, what `ReviewQueue` shows of it (only for the items returned).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page, ReviewQueue}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max 20
  @day 86_400
  # Sorts after any real instant: what has no date goes last.
  @never 9_999_999_999_999_999

  @groups %{
    new: :proposals,
    change: :proposals,
    move: :proposals,
    dispute: :disputes,
    gap: :gaps,
    predicted: :gaps,
    expiry: :expiry,
    access: :access
  }

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd) end)

  defp list(d, actor_id, cmd) do
    limit = Page.limit!(cmd[:limit], @max, @max)
    from = Page.cursor!(:pending, cmd[:cursor])
    actor = Context.resolve!(d, actor_id)
    areas = for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a
    decides = decides(d, actor, areas)
    now = Context.now(d)
    # the vector of a gap finds its possible answer when it is shown; the counter shows none
    pending = pending(d, actor, decides, now, %{vector: !cmd[:count_only]})

    base = %{
      counts: counts(pending),
      areas: decides |> Map.values() |> Enum.concat() |> Enum.uniq() |> Enum.sort(),
      items: [],
      next_cursor: nil
    }

    if cmd[:count_only],
      do: Map.put(base, :total, length(pending)),
      else: page(d, actor, pending, cmd, %{now: now, limit: limit, from: from, base: base})
  end

  defp page(d, actor, pending, cmd, w) do
    sort = cmd[:sort] || :impact
    matching = pending |> describe(d) |> Enum.filter(&matches?(&1, cmd, w.now))
    sorted = matching |> Enum.map(&{key(&1, sort, w.now), &1}) |> Enum.sort_by(&elem(&1, 0))
    rest = Enum.filter(sorted, fn {key, _} -> is_nil(w.from) or key > w.from end)
    {shown, more} = Enum.split(rest, w.limit)

    Map.merge(w.base, %{
      total: length(matching),
      items: present(d, actor, Enum.map(shown, &elem(&1, 1))),
      next_cursor: if(more != [], do: Page.encode(:pending, shown |> List.last() |> elem(0)))
    })
  end

  # Which areas the actor may act on, per kind of decision.
  defp decides(d, actor, areas) do
    for action <- ~w(approve close_gap renew), into: %{} do
      {action, ReviewQueue.may(d, actor, areas, action)}
    end
  end

  # ───────────────────────── what is pending ─────────────────────────

  defp pending(d, actor, decides, now, gap_opts) do
    proposals(d, actor, decides["approve"]) ++
      disputes(d, actor, decides["approve"]) ++
      gaps(d, decides["close_gap"], gap_opts) ++
      expiring(d, actor, decides["renew"], now) ++
      access(d, actor, decides["approve"])
  end

  # The reason is the text; who asked is `who`, and the key it came through `via` (ADR-069).
  defp access(d, actor, areas) do
    for r <- ReviewQueue.waiting_access(d, actor, areas) do
      item(:access, r.id, r.area, r.reason, %{request: r, who: r.requester})
      |> Map.merge(%{via: r.agent && r.agent.name, at: r.created_at})
    end
  end

  defp proposals(d, actor, areas) do
    for c <- ReviewQueue.open_proposals(d, actor, areas) do
      item(type(c.kind), c.id, c.area, c.text, %{
        claim: c,
        who: c.author,
        source: c.source.location
      })
      |> Map.put(:current_text, current_text(d, actor, c))
    end
  end

  defp type(:change), do: :change
  defp type(:move), do: :move
  defp type(_new), do: :new

  defp current_text(d, actor, %{about: about}) when is_binary(about) do
    claim = ReviewQueue.visible(d, actor, about)
    claim && claim.text
  end

  defp current_text(_d, _actor, _claim), do: nil

  defp disputes(d, actor, areas) do
    for {x, claim} <- ReviewQueue.open_disputes(d, actor, areas) do
      item(:dispute, x.id, claim.area, claim.text, %{
        claim: claim,
        dispute: x,
        who: List.first(x.reporters),
        source: claim.source.location
      })
      # the answers say other things of one archived or merged meanwhile (DI9)
      |> Map.merge(%{
        reasons: x.reasons,
        escalates_at: x.escalates_at,
        state: claim.state,
        dispute_type: x.type
      })
    end
  end

  defp gaps(d, areas, opts) do
    for g <- ReviewQueue.open_gaps(d, areas, [:open, :predicted], opts) do
      type = if g.state == :predicted, do: :predicted, else: :gap
      item(type, g.id, g.area, g.question, %{gap: g}) |> Map.put(:count, g.count)
    end
  end

  # Claims that expired, or expire within the network's warning.
  defp expiring(d, actor, areas, now) do
    for c <- ReviewQueue.expiring_claims(d, actor, areas, now) do
      item(:expiry, c.id, c.area, c.text, %{claim: c, source: c.source.location})
      |> Map.merge(%{valid_until: c.valid_until, state: c.state})
    end
  end

  defp item(type, id, area, text, raw) do
    %{
      id: id,
      type: type,
      area: area,
      text: text,
      current_text: nil,
      who: raw[:who],
      via: nil,
      reasons: [],
      source: raw[:source],
      at: nil,
      escalates_at: nil,
      valid_until: nil,
      count: 0,
      dependents: 0,
      raw: raw
    }
  end

  defp counts(pending) do
    empty = %{proposals: 0, disputes: 0, gaps: 0, expiry: 0}
    Enum.reduce(pending, empty, &Map.update(&2, @groups[&1.type], 1, fn n -> n + 1 end))
  end

  # ───────────────────────── dates, origin and impact ─────────────────────────

  # Claims and gaps carry no creation date: it is that of their first event, read in one go.
  defp describe(pending, d) do
    queued = d.events.first_of(d.scope, Enum.map(pending, &stream/1), nil)
    opened = d.events.first_of(d.scope, Enum.map(pending, &stream/1), opening_types())
    imports = d.events.first_of(d.scope, import_streams(pending), ["ImportStarted"])
    Enum.map(pending, &described(&1, d, queued, opened, imports))
  end

  defp opening_types, do: ~w(ProposalCreated DisputeOpened)

  defp stream(%{type: :dispute, id: id}), do: "dispute:" <> id
  defp stream(%{type: type, id: id}) when type in [:gap, :predicted], do: "gap:" <> id
  defp stream(%{type: :access, id: id}), do: "access:" <> id
  defp stream(%{id: id}), do: "claim:" <> id

  defp import_streams(pending) do
    for %{raw: %{claim: %{import: %{job: job}}}} <- pending, uniq: true, do: "import:" <> job
  end

  # a request says itself who asked, through which key and when
  defp described(%{type: :access} = item, _d, _queued, _opened, _imports),
    do: %{item | dependents: 0} |> Map.put(:origin, if(item.via, do: :agent, else: :person))

  defp described(item, d, queued, opened, imports) do
    stream = stream(item)
    event = opened[stream] || queued[stream]
    via = via(item, opened[stream], imports)

    item
    |> Map.merge(%{via: via, origin: origin(item, d, via)})
    |> Map.put(:at, at(item, event, d))
    |> Map.put(:dependents, dependents(d, item))
  end

  defp via(%{type: type, raw: %{claim: claim}}, event, imports)
       when type in [:new, :change, :move, :dispute] do
    job = claim.import && claim.import[:job]
    data_via(event) || data_via(job && imports["import:" <> job])
  end

  defp via(_item, _event, _imports), do: nil

  defp data_via(%{data: data}), do: data[:via]
  defp data_via(_none), do: nil

  defp origin(%{type: type}, _d, _via) when type in [:gap, :predicted, :expiry], do: :network
  defp origin(_item, _d, via) when is_binary(via), do: :agent

  defp origin(item, d, _via) do
    case item.who && d.access.resolve(d.scope, item.who) do
      %{kind: :agent} -> :agent
      _ -> :person
    end
  end

  defp at(%{type: :expiry, raw: %{claim: claim}}, event, d),
    do: ReviewQueue.expiry_since(d, claim, event)

  defp at(_item, nil, _d), do: nil
  defp at(_item, event, _d), do: event.at

  # Nothing can depend on a claim that is still proposed (`link` refuses it): no query for a new one,
  # which is most of a long queue.
  defp dependents(_d, %{type: type}) when type in [:new, :gap, :predicted], do: 0

  defp dependents(d, %{raw: %{claim: claim}}) do
    target = if claim.state == :proposed, do: claim.about || claim.id, else: claim.id
    walk = %{direction: :down, depth: 1, types: [:depends_on, :uses]}
    length(d.graph.walk(d.scope, target, walk))
  end

  # ───────────────────────── filters and order ─────────────────────────

  defp matches?(item, cmd, now) do
    (is_nil(cmd[:kind]) or @groups[item.type] == cmd.kind) and
      (is_nil(cmd[:area]) or item.area == cmd.area) and
      (is_nil(cmd[:origin]) or item.origin == cmd.origin) and
      in_window?(item, cmd[:window], now) and
      words_in?(item, words(cmd[:text]), cmd[:names] || %{})
  end

  defp in_window?(_item, nil, _now), do: true
  defp in_window?(item, :in_2d, now), do: due_within?(item, 2, now)
  defp in_window?(item, :in_7d, now), do: due_within?(item, 7, now)

  defp in_window?(%{at: nil}, :waiting_7d, _now), do: false
  defp in_window?(%{at: at}, :waiting_7d, now), do: DateTime.diff(now, at) > 7 * @day

  defp deadline(item), do: item.escalates_at || item.valid_until

  defp due_within?(item, days, now) do
    due = deadline(item)
    due != nil and DateTime.diff(due, now) <= days * @day
  end

  defp words_in?(_item, [], _names), do: true

  defp words_in?(item, words, names) do
    haystack =
      [item.text, item.current_text, item.who, names[item.who], item.via, item.source]
      |> Enum.concat(item.reasons)
      |> Enum.join(" ")
      |> normalize()

    Enum.all?(words, &String.contains?(haystack, &1))
  end

  defp words(nil), do: []
  defp words(text), do: text |> normalize() |> String.split(" ", trim: true)

  defp normalize(text) do
    text
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^[:alnum:]]+/u, " ")
  end

  # Total keys: the page is what sorts after the key of the last item shown.
  defp key(item, :impact, now) do
    urgent = if due_within?(item, 2, now), do: 0, else: 1
    {urgent, -item.dependents, stamp(item.at), item.id}
  end

  defp key(item, :deadline, _now), do: {stamp(deadline(item)), stamp(item.at), item.id}
  defp key(item, :age, _now), do: {stamp(item.at), item.id}

  defp stamp(nil), do: @never
  defp stamp(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  # ───────────────────────── what is shown ─────────────────────────

  defp present(d, actor, items) do
    claims = for %{type: t, raw: %{claim: c}} <- items, t in [:new, :change, :move], do: c
    proposals = Map.new(ReviewQueue.proposal_views(d, actor, claims), &{&1.id, &1})

    Enum.map(items, fn item ->
      item
      |> Map.put(:view, view(d, actor, item, proposals))
      |> Map.put(:bulk?, item.type == :new and item.dependents == 0)
      |> Map.put(:against_archived?, against_archived?(d, actor, item))
      |> Map.delete(:raw)
    end)
  end

  # A duplicate is upheld by merging, which an archived claim refuses (DI7). Of one the actor does not see,
  # nothing is said.
  defp against_archived?(d, actor, %{type: :dispute, raw: %{dispute: %{type: :duplicate} = x}}) do
    against = x.against && ReviewQueue.visible(d, actor, x.against)
    against != nil and against.state == :archived
  end

  defp against_archived?(_d, _actor, _item), do: false

  defp view(_d, _actor, %{type: :access, raw: %{request: r}}, _proposals),
    do: ReviewQueue.access_view(r)

  defp view(d, actor, %{type: :dispute, raw: %{dispute: x, claim: claim}}, _proposals),
    do: ReviewQueue.dispute_view(d, actor, x, claim)

  defp view(d, actor, %{type: type, raw: %{gap: gap}}, _proposals)
       when type in [:gap, :predicted],
       do: ReviewQueue.gap_view(d, actor, gap)

  defp view(_d, _actor, %{id: id}, proposals), do: proposals[id] || %{}

  # ───────────────────────── paging ─────────────────────────
end

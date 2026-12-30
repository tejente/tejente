defmodule Tejente.Knowledge.Pending.Application.Pending do
  @moduledoc """
  PN1–PN7: everything waiting for the actor and the calling key, in one ordered, paged answer, or only how
  much (`summary`). Read only: nothing is run, changed or emitted.

  `cmd`: `summary`, `headline`, `types` (atoms), `area`, `phase` (PN27: only the `work` items of the works of
  that phase, ADR-088), `limit` (1–100, default 20), `cursor`.
  `opts`: `permissions` (required: those of the caller, which pick the sources), `key`, `key_id`,
  `available` (HO4), `sources` (default `Sources.all/0`) and `views` (DG16: each item also carries its
  `view`, what a screen or a picture needs to write it in another language).

  The items come from the prepared tray of the key (PN14, ADR-073) when it is up to date: then the tables of
  the sources are read only for the items of the page, which are checked again and dropped when they no
  longer exist or are no longer seen. `summary` is served from the tray alone. Without a usable tray (none,
  being built, what it depends on changed, or its changes wait too long) they are read straight from the
  sources, and the tray is asked for. Deps without `trays`, or other `sources`, always read straight.

  Returns `%{totals, groups, next_cursor}`, or with `summary` `%{totals, types}`, or with `headline` (for
  `whoami`, PN25) `%{total, most_urgent}`, the type of the first item in the order of the list.
  """
  alias Tejente.Knowledge.Pending.Application.{Sources, Trays}
  alias Tejente.Knowledge.Pending.Domain.Board
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts),
    do: Context.run(fn -> pending(d, actor_id, cmd, opts) end)

  # The reads share a transaction (PF41): the tray or the tables, and then the answer. A tray that is not
  # usable is asked for in between, outside it: that writes, and it is asked for before the tables are read,
  # so that one is built also when reading them takes longer than a group may.
  defp pending(d, actor_id, cmd, opts) do
    limit = Page.limit!(cmd[:limit], @default, @max)
    from = Page.cursor!(:pending_tool, cmd[:cursor], &position?/1)

    case Deps.reading(d, fn -> prepare(d, actor_id, cmd, opts, {from, limit}) end) do
      {:answered, answer} ->
        answer

      {:direct, ask, w} ->
        if ask, do: :ok = d.trays.request(d.scope, ask)

        Deps.reading(d, fn ->
          answer(d, w, {false, direct(d, w.q, w.sources)}, cmd, opts, {from, limit})
        end)
    end
  end

  # Answers from the tray, or says that the tables have to be read and whether to ask for a tray.
  defp prepare(d, actor_id, cmd, opts, at) do
    q = Trays.query(d, actor_id, opts)
    sources = Trays.held(q, opts[:sources] || Sources.all())
    types = Enum.map(sources, & &1.type())
    :ok = types!(cmd[:types], opts[:sources] || Sources.all())
    :ok = area!(cmd[:area], q)
    w = %{q: q, sources: sources, types: types}

    case tray(d, q, types, opts) do
      {:ok, items} -> {:answered, answer(d, w, {true, items}, cmd, opts, at)}
      {:direct, ask} -> {:direct, ask, w}
    end
  end

  defp answer(d, w, {from_tray?, items}, cmd, opts, {from, limit}) do
    %{q: q, sources: sources, types: types} = w
    cmd = Map.put(cmd, :phase_works, phase_works(d, q, cmd[:phase]))

    listed = if cmd[:types] in [nil, []], do: types, else: Enum.filter(types, &(&1 in cmd.types))

    cond do
      cmd[:headline] ->
        headline(items, cmd)

      cmd[:summary] ->
        items = shaped(items, cmd)
        %{totals: Board.totals(items, listed), types: digest(items, listed, q)}

      true ->
        cmd = Map.put(cmd, :views, opts[:views] == true)
        page(d, q, sources, {from_tray?, items}, listed, cmd, from, limit)
    end
  end

  defp headline(items, cmd) do
    sorted = items |> shaped(cmd) |> Board.sort()
    first = List.first(sorted)

    Context.compact(%{total: length(sorted), most_urgent: first && first.type})
  end

  # From a tray, the items of the page are read again before they are served.
  defp page(d, q, sources, {true, items}, listed, cmd, from, limit) do
    {items, sorted} = checked(d, q, sources, items, cmd, from, limit, MapSet.new())
    listing(d, q, sources, sorted, Board.totals(items, listed), {from, limit, cmd.views})
  end

  defp page(d, q, sources, {false, items}, listed, cmd, from, limit) do
    items = shaped(items, cmd)
    totals = Board.totals(items, listed)
    listing(d, q, sources, Board.sort(items), totals, {from, limit, cmd.views})
  end

  defp direct(d, q, sources),
    do: sources |> Enum.flat_map(& &1.items(d, q, :all)) |> Enum.map(&Trays.placed(&1, q))

  defp shaped(items, cmd),
    do: items |> Board.merge() |> Board.filter(cmd[:types], cmd[:area], cmd.phase_works)

  # Read when asked, whether the items come from a tray or not: the tray keeps no phase.
  defp phase_works(_d, _q, nil), do: nil

  defp phase_works(d, q, phase) do
    for work <- d.work.list(d.scope, %{areas: q.areas, states: Work.standing()}),
        Work.same_phase?(work.phase, phase),
        into: MapSet.new(),
        do: work.id
  end

  # `{:ok, items}` from a usable tray, else `{:direct, profile}`: the profile to ask a tray for, or nil.
  defp tray(%{trays: nil}, _q, _types, _opts), do: {:direct, nil}

  defp tray(d, q, types, opts) do
    if opts[:sources], do: {:direct, nil}, else: stored(d, q, types)
  end

  defp stored(d, q, types) do
    tray = d.trays.get(d.scope, q.key.id)

    cond do
      not current?(d, q, tray) ->
        {:direct, Trays.profile(d, q)}

      # the process is behind: what is new would be missing
      d.trays.lag(d.scope) > d.config.pending_max_lag_s ->
        {:direct, nil}

      true ->
        {:ok, d.scope |> d.trays.items(q.key.id) |> Enum.filter(&(&1.type in types))}
    end
  end

  defp current?(_d, _q, nil), do: false
  defp current?(d, q, tray), do: Trays.current?(d, q, tray)

  # The items of the page, read again from their sources: one that no longer exists or is no longer seen
  # leaves the list, and so the totals, and the next one takes its place (PN15).
  defp checked(d, q, sources, items, cmd, from, limit, seen) do
    sorted = items |> shaped(cmd) |> Board.sort()
    {page, _next} = Board.page(sorted, from, limit)

    case Enum.reject(page, &MapSet.member?(seen, ref(&1))) do
      [] ->
        {shaped(items, cmd), sorted}

      unread ->
        fresh =
          for source <- sources,
              mine = Enum.filter(unread, &(&1.type == source.type())),
              mine != [],
              item <- source.items(d, q, mine),
              do: Trays.placed(item, q)

        stale = MapSet.new(unread, &ref/1)
        items = Enum.reject(items, &MapSet.member?(stale, ref(&1))) ++ fresh
        seen = Enum.reduce(fresh, seen, &MapSet.put(&2, ref(&1)))
        checked(d, q, sources, items, cmd, from, limit, seen)
    end
  end

  defp ref(item), do: {item.type, item.id}

  defp listing(d, q, sources, sorted, totals, {from, limit, views?}) do
    {page, next} = Board.page(sorted, from, limit)

    by_type =
      for source <- sources,
          mine = Enum.filter(page, &(&1.type == source.type())),
          mine != [],
          item <- source.present(d, q, mine),
          into: %{},
          do: {{item.type, item.id}, item}

    groups =
      for group <- page |> Enum.map(&by_type[{&1.type, &1.id}]) |> Board.group() do
        %{
          type: group.type,
          urgency: group.urgency,
          total: totals.by_type[group.type],
          items: Enum.map(group.items, &shown(&1, q, views?))
        }
      end

    Context.compact(%{
      totals: totals,
      groups: groups,
      next_cursor: next && Page.encode(:pending_tool, next)
    })
  end

  defp shown(item, q, views?) do
    Context.compact(%{
      view: if(views?, do: item.view),
      type: item.type,
      id: item.id,
      summary: item.summary,
      area: item.area,
      since: item.since,
      age_seconds: age(item.since, q),
      urgency: item.urgency,
      expires_at: item.expires_at,
      closes_with: item.closes_with
    })
  end

  defp digest(items, types, q) do
    for t <- Board.digest(items, types) do
      Context.compact(%{
        type: t.type,
        total: t.total,
        oldest:
          Context.compact(%{
            id: t.oldest.id,
            since: t.oldest.since,
            age_seconds: age(t.oldest.since, q)
          }),
        next_expiry:
          t.next_expiry && %{id: t.next_expiry.id, expires_at: t.next_expiry.expires_at}
      })
    end
  end

  defp age(nil, _q), do: nil
  defp age(since, q), do: max(DateTime.diff(q.now, since), 0)

  defp types!(nil, _sources), do: :ok

  defp types!(wanted, sources) do
    known = Enum.map(sources, & &1.type())

    if Enum.all?(wanted, &(&1 in known)),
      do: :ok,
      else: Context.fail!(:invalid_input, "types takes #{Enum.join(known, ", ")}")
  end

  # What the actor does not see answers as what does not exist.
  defp area!(nil, _q), do: :ok

  defp area!(area, q) do
    if area in q.areas,
      do: :ok,
      else: Context.fail!(:area_not_found, "Area #{area} not found")
  end

  defp position?({rank, stamp, id}),
    do: is_integer(rank) and is_integer(stamp) and is_binary(id)

  defp position?(_key), do: false
end

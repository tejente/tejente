defmodule Tejente.Knowledge.Test.InMemory.UnitOfWork do
  @moduledoc """
  Locks the areas (sorted), snapshots the network's db and restores it when the
  work raises. Test hooks: `before_next_lock` runs a
  request between the use case's reads and its locks (ADR-017 races);
  `lock_log` records the areas of every call.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.UnitOfWork
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Test.InMemory.{Env, Locks}

  @impl true
  def in_area(scope, area, work), do: in_areas(scope, [area], work)

  @impl true
  def in_areas(scope, areas, work) do
    run_hooks(scope, areas)
    keys = areas |> Enum.uniq() |> Enum.sort()
    locks = Env.get(scope.handle, & &1.locks)
    Enum.each(keys, &Locks.acquire(locks, {scope.network_id, &1}))

    try do
      # the cached phrasings are a table of the same transaction, though the double keeps them apart
      %{db: snapshot, questions: questions} = Env.net(scope)

      try do
        work.(Tx.new(scope, keys))
      rescue
        e ->
          undo = Enum.drop(Env.db(scope).undo, -length(snapshot.undo))
          Env.update_db(scope, fn _ -> snapshot end)
          Env.update_net(scope, &%{&1 | questions: questions})
          Enum.each(undo, &Env.update_net(scope, &1))
          reraise e, __STACKTRACE__
      end
    after
      keys |> Enum.reverse() |> Enum.each(&Locks.release(locks, {scope.network_id, &1}))
    end
  end

  @doc "Runs `fun` once, after the next caller's reads and before it takes its locks."
  def before_next_lock(env, fun),
    do: Env.update(env, &put_in(&1, [:hooks, :before_next_lock], fun))

  @doc "Starts recording the areas of every lock request; read them with `locks/1`."
  def record_locks(env), do: Env.update(env, &put_in(&1, [:hooks, :lock_log], []))

  def locks(env), do: Env.get(env, & &1.hooks.lock_log)

  defp run_hooks(scope, areas) do
    {before, _} =
      Env.get_and_update(scope.handle, fn s ->
        log = s.hooks.lock_log
        hooks = %{s.hooks | before_next_lock: nil, lock_log: log && log ++ [areas]}
        {{s.hooks.before_next_lock, log}, %{s | hooks: hooks}}
      end)

    if before, do: before.()
  end
end

defmodule Tejente.Knowledge.Test.InMemory.EventStore do
  # A position is the place of the event in the log of its network. In the table it is one sequence of the
  # whole instance, which also skips the numbers a rolled-back append took: only its order is promised.
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.EventStore
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def append(tx, events) do
    # the unique index of (network, id) of the table
    ids = Enum.map(Env.db(tx).events ++ events, & &1.id)

    if ids != Enum.uniq(ids),
      do: raise("events_network_id_id_index: the event is already in the log")

    Env.update_db(tx, &%{&1 | events: &1.events ++ events})
  end

  @impl true
  def read(scope, f),
    do: scope |> Env.db() |> Map.fetch!(:events) |> Enum.filter(&matches?(&1, f))

  @impl true
  def first_of(scope, streams, types) do
    wanted = MapSet.new(streams)

    scope
    |> Env.db()
    |> Map.fetch!(:events)
    |> Enum.filter(&(&1.stream in wanted and (is_nil(types) or &1.type in types)))
    |> Enum.reverse()
    |> Map.new(&{&1.stream, &1})
  end

  @impl true
  def notes_of(scope, streams, types, keys, per_stream) do
    wanted = MapSet.new(streams)

    scope
    |> Env.db()
    |> Map.fetch!(:events)
    |> Enum.filter(fn e ->
      e.stream in wanted and e.type in types and
        Enum.any?(keys, &(Map.get(e.data || %{}, &1) != nil))
    end)
    |> Enum.reverse()
    |> Enum.reduce({[], %{}}, fn e, {kept, counts} ->
      n = Map.get(counts, e.stream, 0)

      if n < per_stream,
        do: {[e | kept], Map.put(counts, e.stream, n + 1)},
        else: {kept, counts}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  @impl true
  def changes_of(scope, streams, types, from) do
    wanted = MapSet.new(streams)

    for e <- read(scope, %{types: types, from: from}), e.stream in wanted do
      %{e | data: Map.delete(e.data || %{}, :previous_text)}
    end
  end

  @impl true
  def read_after(scope, after_seq, limit) do
    scope
    |> Env.db()
    |> Map.fetch!(:events)
    |> Enum.with_index(1)
    |> Enum.drop(after_seq)
    |> Enum.take(limit)
    |> Enum.map(fn {event, seq} -> %{seq: seq, event: event} end)
  end

  @impl true
  def recent(scope, f, limit) do
    scope
    |> Env.db()
    |> Map.fetch!(:events)
    |> Enum.with_index(1)
    # of the filter of `read` the adapter applies only the types and the start
    |> Enum.filter(fn {event, _seq} ->
      matches?(event, Map.take(f, [:types, :from])) and (!f[:actor] or event.actor == f.actor) and
        (f[:agent_made] != true or not Map.has_key?(event.data, :human))
    end)
    |> Enum.reverse()
    |> Enum.take(limit)
    |> Enum.map(fn {event, seq} -> %{seq: seq, event: event} end)
  end

  @impl true
  def head(scope), do: scope |> Env.db() |> Map.fetch!(:events) |> length()

  defp matches?(e, f),
    do:
      same?(e.stream, f[:stream]) and same?(e.area, f[:area]) and type?(e, f) and
        in_period?(e.at, f)

  defp same?(_value, nil), do: true
  defp same?(value, wanted), do: value == wanted

  defp type?(e, %{types: types}) when is_list(types), do: e.type in types
  defp type?(_e, _f), do: true

  defp in_period?(at, f),
    do:
      (!f[:from] or DateTime.compare(at, f[:from]) != :lt) and
        (!f[:until] or DateTime.compare(at, f[:until]) != :gt)
end

defmodule Tejente.Knowledge.Test.InMemory.ClaimStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Claims.Domain.ClaimStore
  alias Tejente.Knowledge.Claims.Domain.ClaimRow
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: r |> Env.db() |> Map.fetch!(:claims) |> OMap.get(id)

  @impl true
  def get_many(r, ids) do
    claims = Env.db(r).claims
    ids |> Enum.map(&OMap.get(claims, &1)) |> Enum.reject(&is_nil/1)
  end

  @impl true
  def count_by_area(r, states) do
    r
    |> list(%{states: states})
    |> Enum.frequencies_by(&{&1.area, &1.state})
    |> Enum.sort()
    |> Enum.map(fn {{area, state}, count} -> %{area: area, state: state, count: count} end)
  end

  @impl true
  def count_by_group(r, areas, by) do
    for claim <- list(r, %{}),
        claim.area in areas,
        tag <- groups(claim, by) do
      {{claim.area, tag, claim.visibility}, claim.state}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {{area, tag, visibility}, states} ->
      %{
        area: area,
        tag: tag,
        visibility: visibility,
        count: length(states),
        counts_by_state: Enum.frequencies(states)
      }
    end)
  end

  @impl true
  def members(r, areas, tag, states) do
    for(
      claim <- list(r, %{states: states}),
      claim.area in areas,
      tag == :any or tag in groups(claim, :tag),
      do: %{id: claim.id, area: claim.area, visibility: claim.visibility, state: claim.state}
    )
    |> Enum.sort_by(& &1.id)
  end

  @doc "The groups a claim is in: each of its tags, or none (`nil`)."
  def groups(claim, :tag) do
    case Enum.uniq(claim.tags || []) do
      [] -> [nil]
      tags -> tags
    end
  end

  def groups(_claim, :area), do: [nil]

  @impl true
  def facets(r, ids) do
    for claim <- get_many(r, ids),
        do: %{id: claim.id, area: claim.area, visibility: claim.visibility}
  end

  @impl true
  def list(r, f) do
    r
    |> Env.db()
    |> Map.fetch!(:claims)
    |> OMap.values()
    |> Enum.filter(fn c ->
      placed?(c, f) and sourced?(c, f) and doubted?(c, f[:dispute]) and proposed?(c, f) and
        (!f[:states] or c.state in f[:states]) and
        ends?(c, f[:expiring_before], [:lt]) and
        (c.state == :expired or ends?(c, f[:ended_by], [:lt, :eq]))
    end)
  end

  defp sourced?(c, f),
    do:
      asked?(f[:source_location], c.source[:location]) and
        asked?(f[:vault_ref], c.source[:vault_ref])

  defp proposed?(c, f),
    do: asked?(f[:about], c.about) and asked?(f[:import], c.import && c.import[:job])

  @impl true
  def list_rows(_r, %{areas: []}), do: []

  def list_rows(r, f) do
    for c <- r |> Env.db() |> Map.fetch!(:claims) |> OMap.values(),
        one_of?(f[:areas], c.area),
        c.id == f[:keep] or picked?(c, f),
        do: ClaimRow.of(c, f[:words?] == true)
  end

  defp picked?(c, f),
    do: (!f[:states] or c.state in f[:states]) and described?(c, f) and dated?(c, f)

  defp described?(c, f),
    do:
      asked?(f[:claim_type], c.type) and asked?(f[:author], c.author) and
        (!f[:tag] or f[:tag] in (c.tags || []))

  defp dated?(c, f),
    do:
      ends_as?(c, f[:ends]) and since?(c.valid_from, f[:from], [:gt, :eq]) and
        since?(c.valid_from, f[:until], [:lt, :eq])

  defp ends_as?(_c, nil), do: true
  defp ends_as?(c, :never), do: c.valid_until == nil
  defp ends_as?(c, {:ended, at}), do: c.state == :expired or ends?(c, at, [:lt])

  defp ends_as?(c, {:within, from, to}),
    do: ends?(c, from, [:gt, :eq]) and ends?(c, to, [:lt, :eq])

  defp since?(_at, nil, _orders), do: true
  defp since?(nil, _bound, _orders), do: false
  defp since?(at, bound, orders), do: DateTime.compare(at, bound) in orders

  defp placed?(c, f), do: asked?(f[:area], c.area) and one_of?(f[:areas], c.area)
  defp one_of?(wanted, value), do: is_nil(wanted) or value in wanted

  defp asked?(wanted, value), do: is_nil(wanted) or wanted == value

  defp doubted?(_claim, nil), do: true

  defp doubted?(claim, dispute),
    do: Enum.any?(claim.suspicion_causes, SuspicionCause.dispute_of(dispute))

  defp ends?(_claim, nil, _orders), do: true
  defp ends?(%{valid_until: nil}, _at, _orders), do: false
  defp ends?(claim, at, orders), do: DateTime.compare(claim.valid_until, at) in orders

  @impl true
  def ids(r, states), do: r |> list(%{states: states}) |> Enum.map(& &1.id)

  # The place of a claim in the order of first saves is its `seq`.
  @impl true
  def list_by_expiry(r, areas, states, %DateTime{} = from, limit),
    do: list_by_expiry(r, areas, states, {from, :last}, limit)

  def list_by_expiry(r, areas, states, {from, seq}, limit) do
    after_key = {DateTime.to_unix(from, :microsecond), seq}

    for {c, n} <- r |> Env.db() |> Map.fetch!(:claims) |> OMap.values() |> Enum.with_index(),
        c.area in areas and c.state in states and c.valid_until != nil,
        # an atom sorts after every number: nothing of the instant given comes
        {DateTime.to_unix(c.valid_until, :microsecond), n} > after_key do
      {c, {c.valid_until, n}}
    end
    |> Enum.sort_by(fn {_, {until, n}} -> {DateTime.to_unix(until, :microsecond), n} end)
    |> Enum.take(limit)
  end

  @impl true
  def save(tx, claim) do
    now = Tejente.Knowledge.Test.InMemory.Clock.now(tx)

    Env.update_db(tx, fn db ->
      %{
        db
        | claims: OMap.put(db.claims, claim.id, claim),
          claim_states: db.claim_states ++ [%{id: claim.id, recorded_at: now, snapshot: claim}]
      }
    end)
  end

  @impl true
  def get_at(scope, id, at) do
    scope
    |> Env.db()
    |> Map.fetch!(:claim_states)
    |> Enum.filter(&(&1.id == id and DateTime.compare(&1.recorded_at, at) != :gt))
    |> List.last()
    |> case do
      nil -> nil
      row -> row.snapshot
    end
  end

  @impl true
  def changes(scope, since, until, settled) do
    db = Env.db(scope)
    saves = Enum.sort_by(db.claim_states, & &1.recorded_at, DateTime)

    for {id, mine} <- Enum.group_by(saves, & &1.id),
        claim = OMap.get(db.claims, id),
        claim != nil and claim.kind not in [:change, :move],
        upto = by(mine, until),
        upto != [],
        last = List.last(upto),
        DateTime.after?(last.recorded_at, since) do
      claim
      |> change(mine, by(mine, since), last)
      |> Map.put(:margin, margin(upto, since, settled, last.snapshot))
    end
  end

  defp margin(saves, since, settled, now) do
    saves
    |> by(settled)
    |> Enum.filter(&DateTime.after?(&1.recorded_at, since))
    # of the saves of one instant, the last
    |> Enum.reverse()
    |> Enum.uniq_by(& &1.recorded_at)
    |> Enum.reverse()
    |> Enum.map(fn %{snapshot: was, recorded_at: at} ->
      was
      |> Map.take([:area, :visibility, :state])
      |> Map.merge(%{at: at, same_text?: stated(was) == stated(now)})
    end)
  end

  @impl true
  def states_at(scope, wanted, until) do
    saves =
      scope
      |> Env.db()
      |> Map.fetch!(:claim_states)
      |> by(until)
      |> Enum.sort_by(& &1.recorded_at, DateTime)
      |> Enum.group_by(& &1.id)

    for {id, at} <- wanted,
        mine = Map.get(saves, id, []),
        then = List.last(by(mine, at)),
        then != nil,
        reduce: %{} do
      found ->
        state =
          then.snapshot
          |> Map.take([:area, :visibility, :state])
          |> Map.put(:same_text?, stated(then.snapshot) == stated(List.last(mine).snapshot))

        Map.update(found, id, [{state, then.recorded_at}], &[{state, then.recorded_at} | &1])
    end
    |> Map.new(fn {id, states} ->
      distinct =
        states
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Enum.map(fn {state, ats} -> Map.put(state, :at, Enum.max(ats, DateTime)) end)

      {id, distinct}
    end)
  end

  @impl true
  def snapshots_of(scope, wanted) do
    for {id, at} <- wanted,
        {^id, claim} <- snapshots_at(scope, [id], at),
        into: %{},
        do: {id, claim}
  end

  defp by(saves, nil), do: saves
  defp by(saves, at), do: Enum.reject(saves, &DateTime.after?(&1.recorded_at, at))

  defp change(claim, mine, then, %{snapshot: now, recorded_at: at}) do
    row = %{
      id: claim.id,
      area: claim.area,
      visibility: claim.visibility,
      at: at,
      now: Map.take(now, [:area, :visibility, :state, :type])
    }

    case List.last(then) do
      nil ->
        first = Map.take(hd(mine).snapshot, [:state, :version, :valid_from])
        Map.merge(row, %{before: nil, first: first})

      %{snapshot: was} ->
        same? = stated(was) == stated(now)

        Map.put(
          row,
          :before,
          was |> Map.take([:area, :visibility, :state]) |> Map.put(:same_text?, same?)
        )
    end
  end

  defp stated(claim), do: Map.take(claim, [:text, :type, :scope, :pointer, :context])

  @impl true
  def snapshots_at(scope, ids, at) do
    wanted = MapSet.new(ids)

    scope
    |> Env.db()
    |> Map.fetch!(:claim_states)
    |> by(at)
    |> Enum.sort_by(& &1.recorded_at, DateTime)
    |> Enum.filter(&(&1.id in wanted))
    |> Map.new(&{&1.id, &1.snapshot})
  end

  @impl true
  def list_at(scope, area, at) do
    scope
    |> Env.db()
    |> Map.fetch!(:claim_states)
    |> Enum.filter(&(DateTime.compare(&1.recorded_at, at) != :gt))
    |> Enum.reduce(OMap.new(), &OMap.put(&2, &1.id, &1.snapshot))
    |> OMap.values()
    |> Enum.filter(&(&1.area == area))
  end
end

defmodule Tejente.Knowledge.Test.InMemory.GapStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Gaps.Domain.GapStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).gaps, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).gaps, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def list(r, f) do
    Env.db(r).gaps
    |> OMap.values()
    |> Enum.filter(fn g ->
      (!f[:area] or g.area == f[:area]) and (!f[:areas] or g.area in f.areas) and
        (!f[:states] or g.state in f[:states]) and
        (!f[:proposal] or g.proposal == f[:proposal])
    end)
    |> Enum.map(&if(f[:vector] == false, do: %{&1 | vector: nil}, else: &1))
  end

  @impl true
  def count_by_area(r, areas, states) do
    r
    |> list(%{states: states})
    |> Enum.filter(&(&1.area in areas))
    |> Enum.group_by(&{&1.area, &1.state})
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {{area, state}, gaps} ->
      declared = Enum.count(gaps, &(Tejente.Knowledge.Gaps.Domain.Gap.origin(&1) == :declared))
      %{area: area, state: state, count: length(gaps), declared: declared}
    end)
  end

  @impl true
  def save(tx, gap), do: Env.update_db(tx, &%{&1 | gaps: OMap.put(&1.gaps, gap.id, gap)})
end

defmodule Tejente.Knowledge.Test.InMemory.DisputeStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Disputes.Domain.DisputeStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).disputes, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).disputes, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def find_open_involving(r, claim),
    do: r |> all() |> Enum.filter(&(&1.open and (&1.claim == claim or &1.against == claim)))

  @impl true
  def find_open_involving_any(r, claims),
    do: r |> all() |> Enum.filter(&(&1.open and (&1.claim in claims or &1.against in claims)))

  @impl true
  def involving(r, claims),
    do: r |> all() |> Enum.filter(&(&1.claim in claims or &1.against in claims))

  @impl true
  def list_due(r, now),
    do: r |> all() |> Enum.filter(&(&1.open and DateTime.compare(&1.escalates_at, now) != :gt))

  @impl true
  def count_open_in(r, area) do
    claims = Tejente.Knowledge.Test.InMemory.ClaimStore.list(r, %{area: area})
    ids = MapSet.new(claims, & &1.id)
    Enum.count(all(r), &(&1.open and &1.claim in ids))
  end

  @impl true
  def save(tx, dispute),
    do: Env.update_db(tx, &%{&1 | disputes: OMap.put(&1.disputes, dispute.id, dispute)})

  defp all(r), do: OMap.values(Env.db(r).disputes)
end

defmodule Tejente.Knowledge.Test.InMemory.SubscriptionStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Subscriptions.Domain.SubscriptionStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap, VectorIndex}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).subscriptions, id)

  @impl true
  def for_claim(r, claim), do: r |> all() |> Enum.filter(&(&1.target[:claim] == claim))

  @impl true
  def for_recipient(r, recipient), do: r |> all() |> Enum.filter(&(&1.recipient == recipient))

  @impl true
  def for_area(r, area),
    do: r |> all() |> Enum.filter(&(Map.has_key?(&1.target, :area) and &1.target.area == area))

  # The dot product is the cosine of the table for unit vectors, which the embedders give; the table also
  # refuses a vector of another size than its column.
  @impl true
  def near_queries(r, vector, min_score),
    do:
      r
      |> all()
      |> Enum.filter(
        &(Map.has_key?(&1.target, :query) and
            VectorIndex.dot(&1.target.vector, vector) >= min_score)
      )

  @impl true
  def find_same(r, recipient, target),
    do: r |> all() |> Enum.find(&(&1.recipient == recipient and key(&1.target) == key(target)))

  # what `target_key` holds in the table: an absent tag is the same as a nil one
  defp key(%{claim: claim}), do: {:claim, claim}
  defp key(%{query: q} = t), do: {:query, q, t[:areas] || []}
  defp key(%{area: area} = t), do: {:area, area, t[:tag]}

  @impl true
  def save(tx, sub),
    do: Env.update_db(tx, &%{&1 | subscriptions: OMap.put(&1.subscriptions, sub.id, sub)})

  @impl true
  def remove(tx, id),
    do: Env.update_db(tx, &%{&1 | subscriptions: OMap.delete(&1.subscriptions, id)})

  @impl true
  def remove_for_recipient(tx, recipient) do
    Env.get_and_update_db(tx, fn db ->
      gone = db.subscriptions |> OMap.values() |> Enum.filter(&(&1.recipient == recipient))

      {length(gone),
       %{db | subscriptions: Enum.reduce(gone, db.subscriptions, &OMap.delete(&2, &1.id))}}
    end)
  end

  @impl true
  def remove_expired(tx, now) do
    Env.get_and_update_db(tx, fn db ->
      expired =
        db.subscriptions
        |> OMap.values()
        |> Enum.filter(&(DateTime.compare(&1.until, now) != :gt))

      {length(expired),
       %{db | subscriptions: Enum.reduce(expired, db.subscriptions, &OMap.delete(&2, &1.id))}}
    end)
  end

  defp all(r), do: OMap.values(Env.db(r).subscriptions)
end

defmodule Tejente.Knowledge.Test.InMemory.ImportJobStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Ingest.Domain.ImportJobStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).imports, id)

  @impl true
  def runnable(scope),
    do:
      Env.db(scope).imports |> OMap.values() |> Enum.filter(&(&1.status in [:pending, :running]))

  @impl true
  def all(scope),
    do: Env.db(scope).imports |> OMap.values() |> Enum.reverse()

  @impl true
  def save(tx, job), do: Env.update_db(tx, &%{&1 | imports: OMap.put(&1.imports, job.id, job)})
end

defmodule Tejente.Knowledge.Test.InMemory.DocumentStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Documents.Domain.DocumentStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).documents, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).documents, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def list(r, f),
    do:
      Env.db(r).documents
      |> OMap.values()
      |> Enum.filter(
        &((f[:area] == nil or &1.area == f[:area]) and holds?(&1, :vault_ref, f[:vault_ref]) and
            holds?(&1, :sha256, f[:sha256]) and
            ended?(&1, f[:retained_until]))
      )

  defp holds?(_document, _field, nil), do: true
  defp holds?(document, field, value), do: Enum.any?(document.versions, &(&1[field] == value))

  defp ended?(_document, nil), do: true

  defp ended?(%{status: status, retain_until: until}, at),
    do: status == :active and until != nil and DateTime.compare(until, at) != :gt

  @impl true
  def list_rows(r, f) do
    for document <- list(r, %{area: f[:area]}),
        document.status != :retired,
        do: Tejente.Knowledge.Documents.Domain.DocumentRow.of(document, f)
  end

  @impl true
  def count_active(r, area), do: Enum.count(list(r, %{area: area}), &(&1.status == :active))

  @impl true
  def save(tx, document),
    do: Env.update_db(tx, &%{&1 | documents: OMap.put(&1.documents, document.id, document)})
end

defmodule Tejente.Knowledge.Test.InMemory.FragmentStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Documents.Domain.FragmentStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  # Unlike the table: ids sort here by byte, in Postgres by the collation of the database (`get_many`,
  # `by_vector_ids`, `claims_of`); the generated ids share a prefix and are lower case, so both agree. A save
  # again replaces the whole record, where the upsert keeps `document_id`, `version` and `position`, which the
  # id is made of.
  @impl true
  def list_document(r, document_id) do
    Env.db(r).fragments
    |> OMap.values()
    |> Enum.filter(&(&1.document_id == document_id))
    |> Enum.sort_by(&{&1.version, &1.position})
  end

  @impl true
  def list_version(r, document_id, version),
    do: r |> list_document(document_id) |> Enum.filter(&(&1.version == version))

  @impl true
  # unlike the table (`vector_id` is not null), a fragment with no vector id is accepted here: `Fragment.build`,
  # which every stored fragment comes from, always sets one
  def save_all(tx, fragments) do
    Env.update_db(tx, fn db ->
      %{db | fragments: Enum.reduce(fragments, db.fragments, &OMap.put(&2, &1.id, &1))}
    end)
  end

  @impl true
  def get_many(r, ids) do
    ids
    |> Enum.uniq()
    |> Enum.flat_map(&List.wrap(OMap.get(Env.db(r).fragments, &1)))
    |> Enum.sort_by(&{&1.document_id, &1.version, &1.position})
  end

  @impl true
  def by_vector_ids(r, vector_ids) do
    Env.db(r).fragments
    |> OMap.values()
    |> Enum.filter(&(&1.vector_id in vector_ids))
    |> Enum.sort_by(&{&1.document_id, -&1.version, &1.position})
  end

  @impl true
  def link(tx, claim_id, fragment_id, excerpt \\ nil) do
    Env.update_db(tx, fn db ->
      link = {claim_id, fragment_id, excerpt}

      if Enum.any?(db.fragment_links, &match?({^claim_id, ^fragment_id, _}, &1)),
        do: db,
        else: %{db | fragment_links: db.fragment_links ++ [link]}
    end)
  end

  @impl true
  def excerpts(r, claim_id) do
    for {c, f, excerpt} <- Env.db(r).fragment_links, c == claim_id, into: %{}, do: {f, excerpt}
  end

  @impl true
  def linked(r, claim_id) do
    ids = for {c, f, _} <- Env.db(r).fragment_links, c == claim_id, do: f
    get_many(r, ids)
  end

  @impl true
  def claims_of(r, fragment_ids) do
    for {c, f, _} <- Enum.sort(Env.db(r).fragment_links), f in fragment_ids, reduce: %{} do
      acc -> Map.update(acc, f, [c], &(&1 ++ [c]))
    end
  end

  @impl true
  def delete_document(tx, document_id) do
    removed = list_document(tx, document_id)

    Env.update_db(tx, fn db ->
      ids = MapSet.new(removed, & &1.id)
      links = Enum.reject(db.fragment_links, fn {_claim, f, _} -> f in ids end)

      %{
        db
        | fragments: Enum.reduce(removed, db.fragments, &OMap.delete(&2, &1.id)),
          fragment_links: links
      }
    end)

    removed
  end
end

defmodule Tejente.Knowledge.Test.InMemory.WorkStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Work.Domain.WorkStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).work, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).work, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def list(r, f) do
    Env.db(r).work
    |> OMap.values()
    |> Enum.filter(
      &((f[:areas] == nil or &1.area in f.areas) and (f[:states] == nil or &1.state in f.states) and
          (f[:claims] == nil or about?(&1, f.claims)))
    )
  end

  defp about?(work, claims), do: Enum.any?(work.links, &(&1.type == :claim and &1.id in claims))

  @impl true
  def count_by_area(r, areas, states) do
    list(r, %{areas: areas, states: states}) |> Enum.frequencies_by(& &1.area)
  end

  @impl true
  def list_rows(_r, %{areas: []}), do: []

  def list_rows(r, f) do
    for work <- list(r, Map.take(f, [:areas, :states])),
        f[:ids] == nil or work.id in f[:ids],
        do: Tejente.Knowledge.Work.Domain.WorkRow.of(work, f[:words?] == true)
  end

  @impl true
  def save(tx, work), do: Env.update_db(tx, &%{&1 | work: OMap.put(&1.work, work.id, work)})
end

defmodule Tejente.Knowledge.Test.InMemory.WorkNoteStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Work.Domain.WorkNoteStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def add(tx, note),
    do: Env.update_db(tx, &%{&1 | work_notes: OMap.put(&1.work_notes, note.id, note)})

  @impl true
  def get(r, work_id, id) do
    case OMap.get(Env.db(r).work_notes, id) do
      %{work_id: ^work_id} = note -> note
      _ -> nil
    end
  end

  @impl true
  def count(r, work_id), do: length(of(r, work_id))

  @impl true
  def page(r, work_id, before, limit) do
    of(r, work_id)
    |> Enum.filter(&(is_nil(before) or &1.n < before))
    |> Enum.sort_by(& &1.n, :desc)
    |> Enum.take(limit)
  end

  @impl true
  def remove(tx, id, by, at) do
    Env.update_db(tx, fn db ->
      case OMap.get(db.work_notes, id) do
        nil ->
          db

        note ->
          gone = %{note | text: nil, removed_by: by, removed_at: at}
          %{db | work_notes: OMap.put(db.work_notes, id, gone)}
      end
    end)
  end

  defp of(r, work_id),
    do: Env.db(r).work_notes |> OMap.values() |> Enum.filter(&(&1.work_id == work_id))
end

defmodule Tejente.Knowledge.Test.InMemory.DependencyStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Work.Domain.DependencyStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def save(tx, dep),
    do: Env.update_db(tx, &%{&1 | dependencies: OMap.put(&1.dependencies, dep.id, dep)})

  @impl true
  def of_works(r, work_ids), do: Enum.filter(all(r), &(&1.work_id in work_ids))

  @impl true
  def dependents(r, work_id),
    do: Enum.filter(all(r), &(&1.depends_on == work_id and is_nil(&1.removed_at)))

  @impl true
  def waiters(r, target_ids, limit) do
    works = Env.db(r).work

    standing? =
      &match?(%{state: s} when s in [:open, :in_progress, :blocked], OMap.get(works, &1))

    for(
      dep <- all(r),
      dep.depends_on in target_ids,
      standing?.(dep.work_id),
      is_nil(dep.removed_at) or dep.owes_free,
      uniq: true,
      do: dep.work_id
    )
    |> Enum.sort()
    |> Enum.take(limit)
  end

  @impl true
  def reachable(r, ids) do
    live = Enum.filter(all(r), &is_nil(&1.removed_at))
    walk(live, ids, MapSet.new(ids), [])
  end

  defp walk(_live, [], _visited, edges), do: edges

  defp walk(live, ids, visited, edges) do
    found = for dep <- live, dep.work_id in ids, do: {dep.work_id, dep.depends_on}

    onward =
      for {_, to} <- found, not MapSet.member?(visited, to), uniq: true, do: to

    walk(live, onward, Enum.into(onward, visited), edges ++ found)
  end

  @impl true
  def due(r, limit) do
    works = Env.db(r).work
    state = fn id -> with %{state: state} <- OMap.get(works, id), do: state end
    rows = all(r)

    held =
      for dep <- rows,
          is_nil(dep.removed_at),
          state.(dep.depends_on) not in [nil, :done],
          into: MapSet.new(),
          do: dep.work_id

    free =
      for dep <- rows,
          dep.owes_free,
          is_nil(dep.stuck_told_at) or dep.removed_at != nil,
          state.(dep.work_id) != nil,
          not MapSet.member?(held, dep.work_id),
          do: dep.work_id

    stuck =
      for dep <- rows,
          dep.owes_free and is_nil(dep.removed_at) and is_nil(dep.stuck_told_at),
          state.(dep.depends_on) in [:rejected, :obsolete],
          state.(dep.work_id) == :open,
          do: dep.work_id

    (free ++ stuck) |> Enum.uniq() |> Enum.sort() |> Enum.take(limit)
  end

  defp all(r), do: OMap.values(Env.db(r).dependencies)
end

defmodule Tejente.Knowledge.Test.InMemory.HandoffStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Handoffs.Domain.HandoffStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).handoffs, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).handoffs, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def list(r), do: list(r, %{})

  @impl true
  def list(r, f) do
    Env.db(r).handoffs
    |> OMap.values()
    |> Enum.filter(
      &((f[:sides] == nil or &1.sender in f.sides or &1.to in f.sides) and
          (f[:writer] == nil or Enum.any?(&1.messages, fn m -> m.by == f.writer end)) and
          (f[:ended_by] == nil or DateTime.compare(&1.expires_at, f.ended_by) != :gt))
    )
  end

  @impl true
  def save(tx, handoff),
    do: Env.update_db(tx, &%{&1 | handoffs: OMap.put(&1.handoffs, handoff.id, handoff)})

  @impl true
  def delete(tx, id), do: Env.update_db(tx, &%{&1 | handoffs: OMap.delete(&1.handoffs, id)})
end

defmodule Tejente.Knowledge.Test.InMemory.Graph do
  @moduledoc false
  @behaviour Tejente.Knowledge.Graph.Domain.DependencyGraph
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def exists?(r, edge), do: edge in Env.db(r).edges

  @impl true
  def in_degrees(r, nodes) do
    db = Env.db(r)
    wanted = MapSet.new(nodes)

    for(e <- db.edges, MapSet.member?(wanted, e.to), do: {e.to, e.from})
    |> Enum.uniq()
    |> Enum.flat_map(fn {to, from} ->
      case OMap.get(db.claims, from) do
        nil -> []
        claim -> [{to, {claim.area, claim.visibility}}]
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {node, dependents} ->
      groups =
        for {{area, visibility}, count} <- Enum.frequencies(dependents),
            do: %{area: area, visibility: visibility, count: count}

      {node, Enum.sort_by(groups, &{&1.area, &1.visibility})}
    end)
  end

  @impl true
  def area_link_counts(r, types) do
    db = Env.db(r)

    for(
      e <- db.edges,
      !types or e.type in types,
      from = OMap.get(db.claims, e.from),
      to = OMap.get(db.claims, e.to),
      from.area != to.area,
      do: {from.area, from.visibility, to.area, to.visibility}
    )
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.map(fn {{from_area, from_visibility, to_area, to_visibility}, count} ->
      %{
        from_area: from_area,
        from_visibility: from_visibility,
        to_area: to_area,
        to_visibility: to_visibility,
        count: count
      }
    end)
  end

  @impl true
  def group_link_counts(r, areas, by) do
    db = Env.db(r)

    for(
      e <- db.edges,
      from = OMap.get(db.claims, e.from),
      to = OMap.get(db.claims, e.to),
      from.area in areas or to.area in areas,
      from_tag <- tags_within(from, areas, by),
      to_tag <- tags_within(to, areas, by),
      {from.area, from_tag} != {to.area, to_tag},
      do: {from.area, from_tag, from.visibility, to.area, to_tag, to.visibility}
    )
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.map(fn {{from_area, from_tag, from_visibility, to_area, to_tag, to_visibility}, count} ->
      %{
        from_area: from_area,
        from_tag: from_tag,
        from_visibility: from_visibility,
        to_area: to_area,
        to_tag: to_tag,
        to_visibility: to_visibility,
        count: count
      }
    end)
  end

  defp tags_within(claim, areas, by) do
    if claim.area in areas,
      do: Tejente.Knowledge.Test.InMemory.ClaimStore.groups(claim, by),
      else: [nil]
  end

  @impl true
  def add(tx, edge),
    do: Env.update_db(tx, &if(edge in &1.edges, do: &1, else: %{&1 | edges: &1.edges ++ [edge]}))

  @impl true
  def repoint(tx, from, to) do
    Env.update_db(tx, fn db ->
      moved =
        Enum.map(
          db.edges,
          &%{
            &1
            | from: if(&1.from == from, do: to, else: &1.from),
              to: if(&1.to == from, do: to, else: &1.to)
          }
        )

      %{db | edges: moved |> Enum.reject(&(&1.from == &1.to)) |> Enum.uniq()}
    end)
  end

  @impl true
  def frontier(r, nodes, direction, types) do
    db = Env.db(r)
    wanted = MapSet.new(nodes)

    for e <- db.edges,
        !types or e.type in types,
        {near, far} = if(direction == :up, do: {e.from, e.to}, else: {e.to, e.from}),
        MapSet.member?(wanted, near),
        claim = OMap.get(db.claims, far),
        do: Map.merge(e, %{area: claim.area, visibility: claim.visibility})
  end

  @impl true
  def walk_each(r, starts, o), do: Map.new(starts, &{&1, walk(r, &1, o)})

  @impl true
  def walk(r, start, o) do
    db = Env.db(r)
    out = Map.get(o, :except_areas, [])

    edges =
      Enum.reject(db.edges, fn e ->
        Enum.any?([e.from, e.to], fn id ->
          claim = OMap.get(db.claims, id)
          claim != nil and claim.area in out
        end)
      end)

    walk(edges, [start], MapSet.new([start]), 1, o, [])
  end

  defp walk(_edges, [], _visited, _depth, _o, out), do: out
  defp walk(_edges, _frontier, _visited, depth, o, out) when depth > o.depth, do: out

  defp walk(edges, frontier, visited, depth, o, out) do
    {next, visited, found} =
      Enum.reduce(frontier, {[], visited, []}, fn node, acc ->
        edges |> Enum.filter(&type_ok?(&1, o)) |> Enum.reduce(acc, &step(&1, &2, node, depth, o))
      end)

    walk(edges, next, visited, depth + 1, o, out ++ found)
  end

  defp type_ok?(e, o), do: !o[:types] or e.type in o.types

  defp step(e, acc, node, depth, o),
    do: e |> candidates(node, o.direction) |> Enum.reduce(acc, &visit(&1, &2, e, depth))

  defp candidates(e, node, direction) do
    if(direction != :down and e.from == node, do: [e.to], else: []) ++
      if direction != :up and e.to == node, do: [e.from], else: []
  end

  defp visit(n, {next, visited, found}, e, depth) do
    if MapSet.member?(visited, n),
      do: {next, visited, found},
      else: {next ++ [n], MapSet.put(visited, n), found ++ [%{node: n, depth: depth, via: e}]}
  end

  @impl true
  def has_path?(r, from, to, types),
    do:
      r |> walk(from, %{direction: :up, depth: 1000, types: types}) |> Enum.any?(&(&1.node == to))
end

defmodule Tejente.Knowledge.Test.InMemory.VectorIndex do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.VectorIndex
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  # Unlike the table: every row is compared exactly (no approximate index, no overfetch), a vector of any
  # size is taken, and the dot product stands for the cosine, the same for unit vectors.
  def dot(a, b), do: Enum.zip_reduce(a, b, 0, fn x, y, acc -> acc + x * y end)

  @impl true
  def models(scope) do
    Env.get(scope.handle, fn s ->
      s.networks
      |> Map.values()
      |> Enum.flat_map(&OMap.values(&1.db.vectors))
      |> Enum.map(& &1.meta.model)
      |> Enum.uniq()
    end)
  end

  # nothing fixes the size here: it is the one of what is stored
  @impl true
  def dimensions(scope) do
    Env.get(scope.handle, fn s ->
      s.networks
      |> Map.values()
      |> Enum.flat_map(&OMap.values(&1.db.vectors))
      |> Enum.find_value(&length(&1.vector))
    end)
  end

  @impl true
  def upsert(tx, id, vector, meta) do
    meta = meta |> Map.put_new(:claim_id, id) |> Map.put_new(:origin, :text)

    Env.update_db(tx, &%{&1 | vectors: OMap.put(&1.vectors, id, %{vector: vector, meta: meta})})
  end

  @impl true
  def remove(tx, id), do: Env.update_db(tx, &%{&1 | vectors: drop(&1.vectors, id)})

  @impl true
  def remove_aliases(tx, claim_id) do
    match = fn _row, e -> e.meta[:claim_id] == claim_id and e.meta[:origin] == :alias end
    Env.update_db(tx, &%{&1 | vectors: drop_rows(&1.vectors, match)})
  end

  @impl true
  def set_area(tx, claim_id, area, version) do
    Env.update_db(tx, &%{&1 | vectors: move_rows(&1.vectors, claim_id, area, version)})
  end

  @doc false
  def move_rows(rows, claim_id, area, version) do
    Enum.reduce(OMap.entries(rows), rows, fn {id, e}, acc ->
      if e.meta[:claim_id] == claim_id,
        do: OMap.put(acc, id, %{e | meta: Map.merge(e.meta, %{area: area, version: version})}),
        else: acc
    end)
  end

  @doc "Drops the rows of an OMap whose id and entry match."
  def drop_rows(rows, match) do
    Enum.reduce(OMap.entries(rows), rows, fn {id, e}, acc ->
      if match.(id, e), do: OMap.delete(acc, id), else: acc
    end)
  end

  @impl true
  def indexed(scope, ids),
    do: ids |> Enum.uniq() |> Enum.filter(&OMap.has?(Env.db(scope).vectors, &1))

  @impl true
  def nearest(scope, vector, k, f) do
    Env.db(scope).vectors
    |> OMap.entries()
    |> Enum.filter(fn {id, e} -> passes?(e.meta, f) and (!f[:ids] or id in f[:ids]) end)
    |> Enum.map(fn {id, e} -> %{id: e.meta[:claim_id] || id, score: dot(e.vector, vector)} end)
    |> best_per_claim(k)
  end

  @impl true
  def nearest_each(scope, vectors, k, f), do: Enum.map(vectors, &nearest(scope, &1, k, f))

  @doc """
  One hit per claim with its best score, the best first and at most `k`. Equal scores keep the order the rows
  were first saved in, as `min(seq)` does in the table.
  """
  def best_per_claim(hits, k) do
    scores = Enum.group_by(hits, & &1.id, & &1.score)

    hits
    |> Enum.map(& &1.id)
    |> Enum.uniq()
    |> Enum.map(&%{id: &1, score: Enum.max(scores[&1])})
    |> Enum.sort_by(& &1.score, :desc)
    |> Enum.take(k)
  end

  def passes?(meta, f) do
    origins = f[:origins] || [:text]

    (!f[:areas] or meta[:area] in f[:areas]) and (!f[:kinds] or meta[:kind] in f[:kinds]) and
      (meta[:origin] || :text) in origins
  end

  defp drop(vectors, id),
    do: drop_rows(vectors, fn row_id, e -> row_id == id or e.meta[:claim_id] == id end)
end

defmodule Tejente.Knowledge.Test.InMemory.LexicalIndex do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.LexicalIndex
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap, VectorIndex}

  @impl true
  def upsert(tx, id, text, meta) do
    meta = meta |> Map.put_new(:claim_id, id) |> Map.put_new(:origin, :text)

    Env.update_db(tx, &%{&1 | lexical: OMap.put(&1.lexical, id, %{text: text, meta: meta})})
  end

  @impl true
  def remove(tx, id) do
    match = fn row_id, e -> row_id == id or e.meta[:claim_id] == id end
    Env.update_db(tx, &%{&1 | lexical: VectorIndex.drop_rows(&1.lexical, match)})
  end

  @impl true
  def set_area(tx, claim_id, area, version) do
    Env.update_db(
      tx,
      &%{&1 | lexical: VectorIndex.move_rows(&1.lexical, claim_id, area, version)}
    )
  end

  @impl true
  def remove_aliases(tx, claim_id) do
    match = fn _row, e -> e.meta[:claim_id] == claim_id and e.meta[:origin] == :alias end
    Env.update_db(tx, &%{&1 | lexical: VectorIndex.drop_rows(&1.lexical, match)})
  end

  @impl true
  def alias_version(scope, claim_id) do
    Enum.find_value(OMap.values(Env.db(scope).lexical), fn e ->
      if e.meta[:claim_id] == claim_id and e.meta[:origin] == :alias, do: e.meta[:version]
    end)
  end

  @impl true
  def alias_questions(scope, claim_id) do
    # by row id, as the table orders them: byte order here, the database collation there
    for(
      {id, e} <- OMap.entries(Env.db(scope).lexical),
      e.meta[:claim_id] == claim_id and e.meta[:origin] == :alias,
      not String.ends_with?(id, "#src") and not String.ends_with?(id, "#none"),
      do: {id, e.text}
    )
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
  end

  @impl true
  def claims_with_aliases(scope, areas) do
    db = Env.db(scope)

    db.lexical
    |> OMap.entries()
    |> Enum.filter(fn {id, e} ->
      e.meta[:origin] == :alias and not String.ends_with?(id, "#none") and
        (is_nil(areas) or e.meta[:area] in areas)
    end)
    |> Enum.map(fn {_id, e} -> {e.meta[:area], e.meta[:claim_id]} end)
    |> Enum.uniq()
    |> Enum.flat_map(fn {area, id} ->
      case OMap.get(db.claims, id) do
        nil -> []
        claim -> [{area, claim.visibility}]
      end
    end)
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.map(fn {{area, visibility}, count} ->
      %{area: area, visibility: visibility, count: count}
    end)
  end

  @impl true
  def search_each(scope, queries, k, f), do: Enum.map(queries, &search(scope, &1, k, f))

  @doc "Any word of the query, ignoring case and accents; score = how many of them the text has."
  @impl true
  def search(scope, query, k, f) do
    wanted = query |> words() |> Enum.uniq()

    Env.db(scope).lexical
    |> OMap.entries()
    |> Enum.filter(fn {_id, e} -> VectorIndex.passes?(e.meta, f) end)
    |> Enum.map(fn {id, e} ->
      found = MapSet.new(words(e.text))

      %{
        id: e.meta[:claim_id] || id,
        score: Enum.count(wanted, &MapSet.member?(found, &1))
      }
    end)
    |> Enum.filter(&(&1.score > 0))
    |> VectorIndex.best_per_claim(k)
  end

  # Accents are those Unicode decomposes; `unaccent` in the database also turns `ø`, `ß` or `ł` into
  # plain letters.
  def words(text) do
    text
    |> :unicode.characters_to_nfd_binary()
    |> then(&Regex.replace(~r/\p{M}/u, &1, ""))
    |> String.downcase()
    |> then(&Regex.split(~r/[^\p{L}\p{N}]+/u, &1, trim: true))
  end
end

defmodule Tejente.Knowledge.Test.InMemory.Idempotency do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.IdempotencyStore
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Tx}
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def get(scope, key), do: Map.get(Env.db(scope).idempotency, key)

  @impl true
  def save(reader, key, result) do
    in_tx = match?(%Tx{}, reader)

    Env.get_and_update_db(reader, fn db ->
      cond do
        not Map.has_key?(db.idempotency, key) ->
          {:ok, %{db | idempotency: Map.put(db.idempotency, key, result)}}

        in_tx ->
          {:duplicate, db}

        true ->
          {:ok, db}
      end
    end)
    |> case do
      :ok ->
        :ok

      :duplicate ->
        raise DomainError.new(
                :duplicate_request,
                "Another call with the same requestId already ran (#{key}). Retry to get its result."
              )
    end
  end
end

defmodule Tejente.Knowledge.Test.InMemory.Guides do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AreaGuideStore
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def add_example(tx, area, example),
    do: Env.update_db(tx, &%{&1 | guides: &1.guides ++ [%{area: area, example: example}]})

  @impl true
  def remove_examples(tx, area, claim),
    do:
      Env.update_db(tx, fn db ->
        %{db | guides: Enum.reject(db.guides, &(&1.area == area and &1.example[:claim] == claim))}
      end)

  @impl true
  def similar(scope, area, _text, k),
    do:
      Env.db(scope).guides
      |> Enum.filter(&(&1.area == area))
      |> Enum.take(-k)
      |> Enum.map(& &1.example)
end

defmodule Tejente.Knowledge.Test.InMemory.Outbox do
  @moduledoc "Part of the transactional state: a rolled-back write leaves no notice behind."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.OutboxStore
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def enqueue(tx, item),
    do: Env.update_db(tx, &%{&1 | outbox: &1.outbox ++ [Map.put(item, :delivered, false)]})

  @impl true
  def pending(scope, limit),
    do: Env.db(scope).outbox |> Enum.reject(& &1.delivered) |> Enum.take(limit)

  @impl true
  def of_events(scope, events),
    do: Enum.filter(Env.db(scope).outbox, &(&1.event.id in events))

  @impl true
  def mark_delivered(scope, ids) do
    Env.update_db(scope, fn db ->
      %{
        db
        | outbox: Enum.map(db.outbox, &if(&1.id in ids, do: %{&1 | delivered: true}, else: &1))
      }
    end)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.SkillStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Skills.Domain.SkillStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  # A save again replaces the whole record here, while the upsert keeps the columns `kind` of a skill,
  # `skill_id` of a version and `skill_id`, `actor` and `key_id` of an install: the domain never changes them.
  @impl true
  def get(r, id), do: OMap.get(Env.db(r).skills, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).skills, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def find(r, area, name),
    do: Env.db(r).skills |> OMap.values() |> Enum.find(&(&1.area == area and &1.name == name))

  @impl true
  def list(r, f),
    do:
      Env.db(r).skills |> OMap.values() |> Enum.filter(&(f[:areas] == nil or &1.area in f.areas))

  @impl true
  def system(r),
    do: Env.db(r).skills |> OMap.values() |> Enum.find(&(&1.kind == :system))

  @impl true
  def save(tx, skill) do
    case {skill.kind, system(tx)} do
      {:system, %{id: other}} when other != skill.id ->
        raise Tejente.Knowledge.Shared.Domain.DomainError.new(
                :system_skill_exists,
                "The network already has a system skill"
              )

      _ ->
        :ok
    end

    # the unique index `skills_area_name` of the table (SK1)
    case find(tx, skill.area, skill.name) do
      %{id: other} when other != skill.id ->
        raise "skills_area_name: the name is taken in the area"

      _ ->
        Env.update_db(tx, &%{&1 | skills: OMap.put(&1.skills, skill.id, skill)})
    end
  end

  @impl true
  def get_version(r, id), do: OMap.get(Env.db(r).skill_versions, id)

  @impl true
  def versions(r, skill_id),
    do: Env.db(r).skill_versions |> OMap.values() |> Enum.filter(&(&1.skill_id == skill_id))

  @impl true
  def versions_of(r, skill_ids),
    do: Env.db(r).skill_versions |> OMap.values() |> Enum.filter(&(&1.skill_id in skill_ids))

  @impl true
  def list_versions(r, f) do
    Env.db(r).skill_versions
    |> OMap.values()
    |> Enum.filter(
      &((f[:areas] == nil or &1.area in f.areas) and (f[:states] == nil or &1.state in f.states))
    )
  end

  @impl true
  def save_version(tx, version),
    do:
      Env.update_db(
        tx,
        &%{&1 | skill_versions: OMap.put(&1.skill_versions, version.id, version)}
      )

  @impl true
  def get_install(r, skill_id, actor, key_id),
    do:
      Env.db(r).skill_installs
      |> OMap.values()
      |> Enum.find(&(&1.skill_id == skill_id and &1.actor == actor and &1.key_id == key_id))

  @impl true
  def installs_of(r, actor, key_id),
    do:
      Env.db(r).skill_installs
      |> OMap.values()
      |> Enum.filter(&(&1.actor == actor and &1.key_id == key_id))

  @impl true
  def installs(r, skill_id),
    do: Env.db(r).skill_installs |> OMap.values() |> Enum.filter(&(&1.skill_id == skill_id))

  @impl true
  def installs_for(r, skill_ids),
    do: Env.db(r).skill_installs |> OMap.values() |> Enum.filter(&(&1.skill_id in skill_ids))

  @impl true
  def save_install(tx, install) do
    # the unique index `skill_installs_agent` of the table: one record per skill and agent
    case get_install(tx, install.skill_id, install.actor, install.key_id) do
      %{id: other} when other != install.id ->
        raise "skill_installs_agent: the agent already has a record of the skill"

      _ ->
        Env.update_db(
          tx,
          &%{&1 | skill_installs: OMap.put(&1.skill_installs, install.id, install)}
        )
    end
  end

  @impl true
  def get_refusal(r, skill_id, actor, key_id),
    do: OMap.get(Env.db(r).skill_refusals, {skill_id, actor, key_id})

  @impl true
  def save_refusal(tx, refusal) do
    key = {refusal.skill_id, refusal.actor, refusal.key_id}
    Env.update_db(tx, &%{&1 | skill_refusals: OMap.put(&1.skill_refusals, key, refusal)})
    :ok
  end

  @impl true
  def delete_refusal(tx, skill_id, actor, key_id) do
    key = {skill_id, actor, key_id}
    Env.update_db(tx, &%{&1 | skill_refusals: OMap.delete(&1.skill_refusals, key)})
    :ok
  end
end

defmodule Tejente.Knowledge.Test.InMemory.OnboardingStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Onboarding.Domain.OnboardingStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, actor), do: OMap.get(Env.db(r).onboarding_choices, actor)

  @impl true
  def mark_read(tx, actor, at), do: mark(tx, actor, :read_at, at)

  @impl true
  def mark_declined(tx, actor, at), do: mark(tx, actor, :declined_at, at)

  defp mark(tx, actor, field, at) do
    Env.update_db(tx, fn db ->
      choice = OMap.get(db.onboarding_choices, actor) || %{read_at: nil, declined_at: nil}
      choice = Map.update!(choice, field, &(&1 || at))
      %{db | onboarding_choices: OMap.put(db.onboarding_choices, actor, choice)}
    end)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.PointerStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Pointers.Domain.PointerStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  # A revision saved again replaces the whole record, while the upsert keeps its column `pointer_id`, which
  # the domain never changes.
  @impl true
  def get(r, id), do: OMap.get(Env.db(r).pointers, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).pointers, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def list(r, f) do
    Env.db(r).pointers
    |> OMap.values()
    |> Enum.filter(
      &((f[:areas] == nil or &1.area in f.areas) and (f[:states] == nil or &1.state in f.states) and
          (f[:destinations] == nil or &1.destination in f.destinations))
    )
  end

  @impl true
  def list_rows(_r, %{areas: []}), do: []

  def list_rows(r, f),
    do: Enum.map(list(r, f), &Tejente.Knowledge.Pointers.Domain.PointerRow.of/1)

  @impl true
  def save(tx, pointer),
    do: Env.update_db(tx, &%{&1 | pointers: OMap.put(&1.pointers, pointer.id, pointer)})

  @impl true
  def get_revision(r, id), do: OMap.get(Env.db(r).pointer_revisions, id)

  @impl true
  def revisions(r, pointer_id),
    do:
      Env.db(r).pointer_revisions |> OMap.values() |> Enum.filter(&(&1.pointer_id == pointer_id))

  @impl true
  def get_revisions(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).pointer_revisions, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def revisions_of(r, pointer_ids),
    do:
      Env.db(r).pointer_revisions |> OMap.values() |> Enum.filter(&(&1.pointer_id in pointer_ids))

  @impl true
  def list_revisions(r, f) do
    Env.db(r).pointer_revisions
    |> OMap.values()
    |> Enum.filter(
      &((f[:areas] == nil or &1.area in f.areas) and (f[:states] == nil or &1.state in f.states))
    )
  end

  @impl true
  def save_revision(tx, revision),
    do:
      Env.update_db(
        tx,
        &%{&1 | pointer_revisions: OMap.put(&1.pointer_revisions, revision.id, revision)}
      )

  @impl true
  def links_of(r, pointer_id),
    do: Enum.filter(Env.db(r).pointer_links, &(&1.pointer_id == pointer_id))

  @impl true
  def links_from(r, type, ids),
    do: Enum.filter(Env.db(r).pointer_links, &(&1.from_type == type and &1.from_id in ids))

  @impl true
  def put_link(tx, link) do
    Env.update_db(tx, fn db ->
      case Enum.find_index(db.pointer_links, &same?(&1, link)) do
        nil -> %{db | pointer_links: db.pointer_links ++ [link]}
        i -> %{db | pointer_links: List.replace_at(db.pointer_links, i, link)}
      end
    end)
  end

  @impl true
  def delete_link(tx, pointer_id, type, id) do
    key = %{pointer_id: pointer_id, from_type: type, from_id: id}

    Env.update_db(
      tx,
      &%{&1 | pointer_links: Enum.reject(&1.pointer_links, fn l -> same?(l, key) end)}
    )
  end

  defp same?(a, b),
    do: a.pointer_id == b.pointer_id and a.from_type == b.from_type and a.from_id == b.from_id
end

defmodule Tejente.Knowledge.Test.InMemory.EntityStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Entities.Domain.EntityStore
  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityType}
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).entities, id)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).entities, &1)) |> Enum.reject(&is_nil/1)

  # `external_id = NULL` finds nothing in the table
  @impl true
  def find_by_external_id(_r, _area, _type, nil), do: nil

  def find_by_external_id(r, area, type, external_id) do
    Env.db(r).entities
    |> OMap.values()
    |> Enum.find(&(&1.area == area and &1.type == type and &1.external_id == external_id))
  end

  @impl true
  def list(r, f) do
    Env.db(r).entities
    |> OMap.values()
    |> Enum.filter(
      &((f[:areas] == nil or &1.area in f.areas) and (f[:type] == nil or &1.type == f.type))
    )
  end

  @impl true
  def count_of_type(r, area, type),
    do: Enum.count(OMap.values(Env.db(r).entities), &(&1.area == area and &1.type == type))

  @impl true
  def areas_of(r, ids), do: Map.new(get_many(r, ids), &{&1.id, &1.area})

  @impl true
  def save(tx, entity) do
    refuse_taken_identifier!(Env.db(tx), entity)
    Env.update_db(tx, &%{&1 | entities: OMap.put(&1.entities, entity.id, entity)})
  end

  # The partial unique index of the table, by the name Postgres gives it in its error.
  defp refuse_taken_identifier!(_db, %{external_id: nil}), do: :ok

  defp refuse_taken_identifier!(db, entity) do
    if Enum.any?(OMap.values(db.entities), fn other ->
         other.id != entity.id and other.area == entity.area and other.type == entity.type and
           other.external_id == entity.external_id
       end),
       do: raise("entities_external_id: the identifier is taken in this area and type")
  end

  @impl true
  def find_by_names(r, keys) do
    Env.db(r).entities
    |> OMap.values()
    |> Enum.filter(fn entity -> Enum.any?(Entity.names(entity), &(&1 in keys)) end)
  end

  @impl true
  def links(r, entity_id) do
    for {^entity_id, type, target_id} <- Env.db(r).entity_links,
        do: %{type: type, target_id: target_id}
  end

  @impl true
  def add_link(tx, entity_id, type, target_id) do
    link = {entity_id, type, target_id}

    if link in Env.db(tx).entity_links do
      :exists
    else
      Env.update_db(tx, &%{&1 | entity_links: &1.entity_links ++ [link]})
      :added
    end
  end

  @impl true
  def remove_link(tx, entity_id, type, target_id) do
    link = {entity_id, type, target_id}

    if link in Env.db(tx).entity_links do
      Env.update_db(tx, &%{&1 | entity_links: List.delete(&1.entity_links, link)})
      :removed
    else
      :missing
    end
  end

  @impl true
  def remove_links(tx, entity_id),
    do:
      Env.update_db(tx, fn db ->
        %{db | entity_links: Enum.reject(db.entity_links, &(elem(&1, 0) == entity_id))}
      end)

  @impl true
  def get_type(r, area, name),
    do: OMap.get(Env.db(r).entity_types, {area, EntityType.key(name)})

  @impl true
  def list_types(r, f) do
    Env.db(r).entity_types
    |> OMap.values()
    |> Enum.filter(&(f[:areas] == nil or &1.area in f.areas))
  end

  @impl true
  def save_type(tx, type) do
    key = {type.area, EntityType.key(type.name)}
    Env.update_db(tx, &%{&1 | entity_types: OMap.put(&1.entity_types, key, type)})
  end

  @impl true
  def delete_type(tx, area, name) do
    key = {area, EntityType.key(name)}
    Env.update_db(tx, &%{&1 | entity_types: OMap.delete(&1.entity_types, key)})
  end

  @impl true
  def delete(tx, id),
    do: Env.update_db(tx, &%{&1 | entities: OMap.delete(&1.entities, id)})

  @impl true
  def entities_of(r, type, target_id) do
    for {entity_id, ^type, ^target_id} <- Env.db(r).entity_links, do: entity_id
  end

  @impl true
  def counts(r, areas) do
    Env.db(r).entities
    |> OMap.values()
    |> Enum.reject(&Entity.merged?/1)
    |> Enum.filter(&(areas == nil or &1.area in areas))
    |> Enum.frequencies_by(&{&1.area, &1.type})
    |> Enum.sort()
    |> Enum.map(fn {{area, type}, count} -> %{area: area, type: type, count: count} end)
  end

  @impl true
  def save_tombstone(tx, tombstone) do
    Env.update_db(tx, fn db ->
      if OMap.has?(db.entity_tombstones, tombstone.id),
        do: db,
        else: %{db | entity_tombstones: OMap.put(db.entity_tombstones, tombstone.id, tombstone)}
    end)
  end

  @impl true
  def get_tombstone(r, id), do: OMap.get(Env.db(r).entity_tombstones, id)

  @impl true
  def list_tombstones(r, areas) do
    Env.db(r).entity_tombstones
    |> OMap.values()
    |> Enum.filter(&(areas == nil or &1.area in areas))
  end
end

defmodule Tejente.Knowledge.Test.InMemory.EntityPurge do
  @moduledoc """
  The purge of an entity in the in-memory world: the same tables as the Ecto adapter, matched by id (and by
  the exact text for the examples of an area). A row that mentions an id anywhere is found by looking at its
  printed form, which is what the adapter does with `strpos` over the JSON.
  """
  @behaviour Tejente.Knowledge.Entities.Domain.EntityPurge
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap, VectorIndex}

  @impl true
  def purge(tx, %{entities: entities, claims: claims} = request) do
    ids = entities ++ claims
    pointers = Map.get(request, :pointers, [])
    mentioned = ids ++ pointers ++ Map.get(request, :revisions, [])
    texts = request |> Map.get(:texts, []) |> Enum.reject(&(&1 in [nil, ""]))
    names = request |> Map.get(:names, []) |> Enum.filter(&(String.length(&1) >= 3))
    db = Env.db(tx)

    predicted =
      for {id, gap} <- OMap.entries(db.gaps),
          Gap.origin(gap) == :searched,
          names_in?(gap.question, names),
          do: id

    asked = pointer_gaps(db, pointers)

    disputes =
      for {id, d} <- OMap.entries(db.disputes), d.claim in claims or d.against in claims, do: id

    streams =
      Enum.map(claims, &"claim:#{&1}") ++
        Enum.map(entities, &"entity:#{&1}") ++
        Enum.map(disputes, &"dispute:#{&1}") ++
        Enum.map(pointers, &"pointer:#{&1}") ++ Enum.map(predicted ++ asked, &"gap:#{&1}")

    before = sizes(tx)
    net_before = Env.net(tx)
    works = Enum.count(OMap.values(db.work), &links_claim?(&1, claims))

    Env.update_db(tx, fn db ->
      %{
        db
        | events:
            Enum.map(db.events, fn e ->
              if e.stream in streams, do: %{e | data: %{purged: true}}, else: e
            end),
          disputes: reject_map(db.disputes, &(&1.claim in claims or &1.against in claims)),
          gaps: drop_keys(db.gaps, predicted ++ asked),
          claims: drop_keys(db.claims, claims),
          claim_states: Enum.reject(db.claim_states, &(&1.id in claims)),
          vectors:
            VectorIndex.drop_rows(db.vectors, &indexed?(&1, &2, claims ++ predicted ++ asked)),
          lexical:
            VectorIndex.drop_rows(db.lexical, &indexed?(&1, &2, claims ++ predicted ++ asked)),
          fragment_links: Enum.reject(db.fragment_links, fn {claim, _, _} -> claim in claims end),
          edges: Enum.reject(db.edges, &(&1.from in claims or &1.to in claims)),
          # only who follows the claim: the `claim` column of the table
          subscriptions: reject_map(db.subscriptions, &(&1.target[:claim] in claims)),
          outbox: Enum.reject(db.outbox, &mentions?(&1, mentioned)),
          idempotency:
            Map.reject(db.idempotency, fn {_key, result} -> mentions?(result, mentioned) end),
          handoffs: reject_map(db.handoffs, &mentions?(&1, mentioned)),
          guides: Enum.reject(db.guides, &example_of?(&1.example, texts)),
          work: OMap.entries(db.work) |> unlink_works(db.work, claims),
          entity_links: Enum.reject(db.entity_links, &(elem(&1, 0) in entities)),
          pointer_links: drop_links(db.pointer_links, ids)
      }
    end)

    Env.update_net(tx, fn net ->
      %{
        net
        | usage:
            Enum.reject(
              net.usage,
              &(Enum.any?(&1.result_ids, fn id -> id in claims end) or
                  names_in?(&1[:question], names))
            ),
          questions:
            Map.reject(net.questions, fn {key, _} -> hd(String.split(key, "@")) in claims end),
          verdicts:
            Map.reject(net.verdicts, fn {{_hash, claim, _v, _m}, _} -> claim in claims end)
      }
    end)

    after_ = sizes(tx)
    keep_undo(tx, net_before)

    rows =
      for {table, n} <- before, after_[table] != n, into: %{} do
        {table, abs(n - after_[table])}
      end
      |> Map.put_new("events", count_neutral(db, streams))
      |> Map.put("work_items", works)
      |> Map.reject(fn {_, n} -> n == 0 end)

    %{rows: rows, gaps: predicted}
  end

  # The usage, the questions and the verdicts live outside the transactional db (they are written outside
  # transactions), but what the purge removes from them comes back if its transaction fails.
  defp keep_undo(tx, before) do
    now = Env.net(tx)
    usage = before.usage -- now.usage
    questions = Map.drop(before.questions, Map.keys(now.questions))
    verdicts = Map.drop(before.verdicts, Map.keys(now.verdicts))

    undo = fn net ->
      %{
        net
        | usage:
            Enum.sort_by(net.usage ++ usage, &Enum.find_index(before.usage, fn e -> e == &1 end)),
          questions: Map.merge(questions, net.questions),
          verdicts: Map.merge(verdicts, net.verdicts)
      }
    end

    Env.update_db(tx, &%{&1 | undo: [undo | &1.undo]})
  end

  defp links_claim?(work, claims),
    do: Enum.any?(work.links, &(&1.type == :claim and &1.id in claims))

  defp pointer_gaps(db, pointers) do
    for {id, gap} <- OMap.entries(db.gaps),
        Enum.any?(pointers, &String.contains?(gap.question, "(#{&1})")),
        String.starts_with?(gap.question, ["How is the data of ", "A pointer ("]),
        do: id
  end

  defp drop_links(links, ids), do: Enum.reject(links, &(&1.from_id in ids))

  # The words of the text have the words of a name inside, as `Entity.fold/1` writes them.
  # Unlike the table, `Entity.fold/1` keeps `ø`, `ß` or `ł`: a text that writes a name with them matches
  # here as there, one that writes it with the plain letters only there.
  # For the same reason the length limit of a name is that of `Entity.fold/1` here: the table applies it
  # again once folded, so a name it shortens (`km²`, `siʻ`) still matches, here only, a text written so.
  defp names_in?(nil, _names), do: false
  defp names_in?(_text, []), do: false

  defp names_in?(text, names) do
    padded = " " <> Entity.fold(text) <> " "
    Enum.any?(names, &String.contains?(padded, " " <> &1 <> " "))
  end

  defp count_neutral(db, streams), do: Enum.count(db.events, &(&1.stream in streams))

  defp sizes(tx) do
    db = Env.db(tx)
    net = Env.net(tx)

    %{
      "claims" => OMap.size(db.claims),
      "claim_states" => length(db.claim_states),
      "vector_index" => OMap.size(db.vectors),
      "lexical_index" => OMap.size(db.lexical),
      "claim_fragments" => length(db.fragment_links),
      "edges" => length(db.edges),
      "disputes" => OMap.size(db.disputes),
      "gaps" => OMap.size(db.gaps),
      "subscriptions" => OMap.size(db.subscriptions),
      "notice_outbox" => length(db.outbox),
      "idempotency" => map_size(db.idempotency),
      "handoffs" => OMap.size(db.handoffs),
      "guide_examples" => length(db.guides),
      "entity_links" => length(db.entity_links),
      "pointer_links" => length(db.pointer_links),
      "usage_log" => length(net.usage),
      "question_cache" => map_size(net.questions),
      "answer_verdicts" => map_size(net.verdicts)
    }
  end

  defp indexed?(row_id, row, claims), do: row_id in claims or row.meta[:claim_id] in claims

  defp drop_keys(omap, keys), do: Enum.reduce(keys, omap, &OMap.delete(&2, &1))

  defp reject_map(omap, fun),
    do:
      Enum.reduce(OMap.entries(omap), omap, fn {id, value}, acc ->
        if fun.(value), do: OMap.delete(acc, id), else: acc
      end)

  defp mentions?(term, ids) do
    printed = inspect(term, limit: :infinity, printable_limit: :infinity)
    Enum.any?(ids, &String.contains?(printed, &1))
  end

  defp example_of?(example, texts),
    do: example[:claim_text] in texts or example[:excerpt] in texts

  defp unlink_works(entries, omap, claims) do
    Enum.reduce(entries, omap, fn {id, work}, acc ->
      links = Enum.reject(work.links, &(&1.type == :claim and &1.id in claims))
      if links == work.links, do: acc, else: OMap.put(acc, id, %{work | links: links})
    end)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.AccessStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.AccessRequests.Domain.AccessStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get_request(r, id), do: OMap.get(Env.db(r).access_requests, id)

  @impl true
  def list_requests(r, f) do
    Env.db(r).access_requests
    |> OMap.values()
    |> Enum.filter(
      &((f[:areas] == nil or &1.area in f.areas) and
          (f[:requester] == nil or &1.requester == f.requester) and
          (f[:states] == nil or &1.state in f.states))
    )
  end

  # Unlike the table (`access_requests_one_open`: one open request per person and area), the double lets a
  # person hold several open requests: the use case refuses the second one before it writes, and the paging
  # tests need many requests of one person. The Ecto contract test checks the unique index.
  @impl true
  def save_request(tx, request),
    do:
      Env.update_db(
        tx,
        &%{&1 | access_requests: OMap.put(&1.access_requests, request.id, request)}
      )

  @impl true
  def get_grant(r, id), do: OMap.get(Env.db(r).access_grants, id)

  @impl true
  def list_grants(r, f) do
    Env.db(r).access_grants
    |> OMap.values()
    |> Enum.filter(
      &((f[:beneficiary] == nil or &1.beneficiary == f.beneficiary) and
          (f[:states] == nil or &1.state in f.states))
    )
  end

  @impl true
  def save_grant(tx, grant),
    do: Env.update_db(tx, &%{&1 | access_grants: OMap.put(&1.access_grants, grant.id, grant)})
end

defmodule Tejente.Knowledge.Test.InMemory.WorkflowStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Workflows.Domain.WorkflowStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  # A version saved again replaces the whole record, while the upsert keeps its columns `workflow_id`,
  # `number` and `area`, which the domain never changes.
  @impl true
  def get(r, id), do: OMap.get(Env.db(r).workflows, id)

  @impl true
  def list(r, filter), do: Env.db(r).workflows |> OMap.values() |> where(filter)

  @impl true
  def save(tx, workflow) do
    open = Tejente.Knowledge.Workflows.Domain.Workflow.open_states()

    # the unique index `workflows_one_per_area` of the table
    if workflow.state in open and
         Enum.any?(
           list(tx, %{areas: [workflow.area], states: open}),
           &(&1.id != workflow.id)
         ),
       do: raise("workflows_one_per_area: the area has a proposed or active workflow")

    Env.update_db(tx, &%{&1 | workflows: OMap.put(&1.workflows, workflow.id, workflow)})
  end

  @impl true
  def get_version(r, id), do: OMap.get(Env.db(r).workflow_versions, id)

  @impl true
  def versions(r, workflow_id) do
    Env.db(r).workflow_versions
    |> OMap.values()
    |> Enum.filter(&(&1.workflow_id == workflow_id))
    |> Enum.sort_by(& &1.number)
  end

  @impl true
  def list_versions(r, filter), do: Env.db(r).workflow_versions |> OMap.values() |> where(filter)

  @impl true
  def save_version(tx, version) do
    others = Enum.reject(versions(tx, version.workflow_id), &(&1.id == version.id))

    # the unique indexes `workflow_versions_number` and `workflow_versions_one_pending` of the table
    if Enum.any?(others, &(&1.number == version.number)),
      do: raise("workflow_versions_number: the workflow has a version with that number")

    if version.state == :pending and Enum.any?(others, &(&1.state == :pending)),
      do: raise("workflow_versions_one_pending: the workflow has a pending version")

    Env.update_db(
      tx,
      &%{&1 | workflow_versions: OMap.put(&1.workflow_versions, version.id, version)}
    )
  end

  defp where(items, filter),
    do:
      Enum.filter(items, fn item ->
        (is_nil(filter[:areas]) or item.area in filter.areas) and
          (is_nil(filter[:states]) or item.state in filter.states)
      end)
end

defmodule Tejente.Knowledge.Test.InMemory.CaseStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Cases.Domain.CaseStore

  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  # A case saved again replaces the whole record, while the upsert keeps its columns `area` and `workflow_id`,
  # which the domain never changes.
  @impl true
  def get(r, id), do: OMap.get(Env.db(r).cases, id)

  @impl true
  def list(r, filter) do
    found = Env.db(r).cases |> OMap.values() |> Enum.filter(&listed?(&1, filter))

    if filter[:limit], do: Enum.take(found, filter.limit), else: found
  end

  defp listed?(c, filter),
    do:
      any_of?(filter[:areas], c.area) and any_of?(filter[:states], c.state) and
        same?(filter[:workflow_id], c.workflow_id) and same?(filter[:version], c.version) and
        in_period?(c, filter[:period])

  defp any_of?(wanted, value), do: is_nil(wanted) or value in wanted
  defp same?(wanted, value), do: is_nil(wanted) or value == wanted

  defp in_period?(_case, nil), do: true
  defp in_period?(%{state: :open}, _period), do: true

  defp in_period?(c, period),
    do:
      (is_nil(c.ended_at) or DateTime.compare(c.ended_at, period.since) != :lt) and
        (is_nil(c.created_at) or DateTime.compare(c.created_at, period.until) != :gt)

  @impl true
  def get_many(r, ids),
    do: ids |> Enum.map(&OMap.get(Env.db(r).cases, &1)) |> Enum.reject(&is_nil/1)

  @impl true
  def list_rows(_r, %{areas: []}), do: []

  def list_rows(r, f),
    do: Enum.map(list(r, f), &Tejente.Knowledge.Cases.Domain.CaseRow.of/1)

  @impl true
  def save(tx, c), do: Env.update_db(tx, &%{&1 | cases: OMap.put(&1.cases, c.id, c)})
end

defmodule Tejente.Knowledge.Test.InMemory.SecretStore do
  @moduledoc "One-time secrets in memory. Each write is one atomic update of the world."
  @behaviour Tejente.Knowledge.Secrets.Domain.SecretStore

  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def insert(tx, secret),
    do: Env.update_db(tx, &%{&1 | secrets: OMap.put(&1.secrets, secret.id, secret)})

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).secrets, id)

  @impl true
  def find(r, token_hash, now),
    do: Enum.find(all(r), &(&1.token_hash == token_hash and Secret.pending?(&1, now)))

  @impl true
  def list(r, owner), do: r |> all() |> Enum.filter(&(&1.owner == owner)) |> Enum.reverse()

  @impl true
  def due(r, now),
    do: Enum.filter(all(r), &(&1.state == :pending and not Secret.pending?(&1, now)))

  defp all(r), do: OMap.values(Env.db(r).secrets)

  @impl true
  def take(tx, id, now) do
    Env.get_and_update_db(tx, fn db ->
      s = OMap.get(db.secrets, id)

      if s && Secret.pending?(s, now),
        do: {{:ok, %{ciphertext: s.ciphertext, iv: s.iv}}, empty(db, s, :collected, now)},
        else: {:gone, db}
    end)
  end

  @impl true
  def close(tx, id, state, now) do
    Env.get_and_update_db(tx, fn db ->
      s = OMap.get(db.secrets, id)

      if s && s.state == :pending && Secret.pending?(s, now) == (state == :cancelled),
        do: {:ok, empty(db, s, state, now)},
        else: {:gone, db}
    end)
  end

  defp empty(db, s, state, now) do
    closed = %{s | state: state, ciphertext: nil, iv: nil, token_hash: nil, closed_at: now}
    %{db | secrets: OMap.put(db.secrets, s.id, closed)}
  end

  @impl true
  def add_pin(tx, pin) do
    Env.update_db(tx, fn db ->
      pins = Enum.reduce(OMap.values(db.secret_pins), db.secret_pins, &supersede(&2, &1, pin))
      full = Map.merge(pin, %{attempts: 0, used_at: nil})
      %{db | secret_pins: OMap.put(pins, pin.id, full)}
    end)
  end

  # a new PIN leaves the older ones of its secret unusable
  defp supersede(pins, old, new) do
    if old.secret_id == new.secret_id and old.used_at == nil,
      do: OMap.put(pins, old.id, %{old | used_at: new.inserted_at}),
      else: pins
  end

  @impl true
  def count_pins(r, by, value, since) do
    field = Map.fetch!(%{secret: :secret_id, email: :email, ip: :ip_hash}, by)

    Enum.count(
      pins(r),
      &(Map.fetch!(&1, field) == value and DateTime.compare(&1.inserted_at, since) != :lt)
    )
  end

  defp pins(r), do: OMap.values(Env.db(r).secret_pins)

  @impl true
  def claim_attempt(tx, secret_id, now, max) do
    Env.get_and_update_db(tx, fn db ->
      live =
        Enum.find(
          OMap.values(db.secret_pins),
          &(&1.secret_id == secret_id and &1.used_at == nil and &1.attempts < max and
              DateTime.compare(&1.expires_at, now) == :gt)
        )

      if live do
        pins = OMap.put(db.secret_pins, live.id, %{live | attempts: live.attempts + 1})
        {{:ok, Map.take(live, [:id, :salt, :pin_hash])}, %{db | secret_pins: pins}}
      else
        {:error, db}
      end
    end)
  end

  @impl true
  def use_pin(tx, id, now) do
    Env.update_db(tx, fn db ->
      pin = OMap.get(db.secret_pins, id)
      %{db | secret_pins: OMap.put(db.secret_pins, id, %{pin | used_at: now})}
    end)
  end

  @impl true
  def purge_pins(tx, before) do
    Env.update_db(tx, fn db ->
      gone = Enum.filter(OMap.values(db.secret_pins), &spent?(&1, db, before))
      %{db | secret_pins: Enum.reduce(gone, db.secret_pins, &OMap.delete(&2, &1.id))}
    end)
  end

  defp spent?(pin, db, before) do
    secret = OMap.get(db.secrets, pin.secret_id)
    request = OMap.get(db.secret_requests, pin.secret_id)

    DateTime.compare(pin.inserted_at, before) == :lt and
      (secret == nil or secret.state != :pending) and
      (request == nil or request.state != :waiting)
  end

  @impl true
  def log(tx, entry), do: Env.update_db(tx, &%{&1 | secret_audit: [entry | &1.secret_audit]})

  @impl true
  def audit(r, filter, %{limit: limit, before: before}) do
    lines(r, filter)
    |> Enum.filter(&(before == nil or position(&1) < position(before)))
    |> Enum.sort_by(&position/1, :desc)
    |> Enum.take(limit)
  end

  @impl true
  def audit_total(r, filter), do: length(lines(r, filter))

  defp lines(r, filter),
    do: Enum.filter(Env.db(r).secret_audit, &(filter == :all or filter == {:owner, &1.owner}))

  defp position({at, id}), do: {DateTime.to_unix(at, :microsecond), id}
  defp position(line), do: position({line.at, line.id})

  @impl true
  def count_audit(r, secret_id, action),
    do: Enum.count(Env.db(r).secret_audit, &(&1.secret_id == secret_id and &1.action == action))
end

defmodule Tejente.Knowledge.Test.InMemory.SecretRequestStore do
  @moduledoc "Requested secrets in memory. Each write is one atomic update of the world."
  @behaviour Tejente.Knowledge.Secrets.Domain.SecretRequestStore

  alias Tejente.Knowledge.Secrets.Domain.SecretRequest
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def insert(tx, request),
    do:
      Env.update_db(
        tx,
        &%{&1 | secret_requests: OMap.put(&1.secret_requests, request.id, request)}
      )

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).secret_requests, id)

  @impl true
  def find(r, token_hash, now),
    do:
      Enum.find(
        all(r),
        &(&1.token_hash == token_hash and &1.state == :waiting and SecretRequest.live?(&1, now))
      )

  @impl true
  def list(r, owner, user_id),
    do:
      r
      |> all()
      |> Enum.filter(&(&1.owner == owner and &1.owner_user_id == user_id))
      |> Enum.reverse()

  @impl true
  def due(r, now),
    do: Enum.filter(all(r), &(open?(&1) and not SecretRequest.live?(&1, now)))

  defp all(r), do: OMap.values(Env.db(r).secret_requests)
  defp open?(request), do: request.state in [:waiting, :pasted]

  @impl true
  def paste(tx, id, %{ciphertext: ciphertext, iv: iv}, now) do
    change(tx, id, &(&1.state == :waiting and SecretRequest.live?(&1, now)), fn r ->
      {:ok,
       %{r | state: :pasted, ciphertext: ciphertext, iv: iv, token_hash: nil, pasted_at: now}}
    end)
  end

  @impl true
  def take(tx, id, now) do
    change(tx, id, &(&1.state == :pasted and SecretRequest.live?(&1, now)), fn r ->
      {{:ok, %{ciphertext: r.ciphertext, iv: r.iv}}, empty(r, :revealed, now)}
    end)
  end

  @impl true
  def close(tx, id, state, now) do
    change(
      tx,
      id,
      &(open?(&1) and SecretRequest.live?(&1, now) == (state == :cancelled)),
      &{:ok, empty(&1, state, now)}
    )
  end

  defp change(tx, id, allowed?, fun) do
    Env.get_and_update_db(tx, fn db ->
      request = OMap.get(db.secret_requests, id)

      if request && allowed?.(request) do
        {reply, changed} = fun.(request)
        {reply, %{db | secret_requests: OMap.put(db.secret_requests, id, changed)}}
      else
        {:gone, db}
      end
    end)
  end

  defp empty(request, state, now),
    do: %{request | state: state, ciphertext: nil, iv: nil, token_hash: nil, closed_at: now}
end

defmodule Tejente.Knowledge.Test.InMemory.SecretCipher do
  @moduledoc """
  A stand-in for the encryption at rest: what it keeps is not the text, and opens only for the same network,
  secret and key. `vault_key` of the world says whether there is one.
  """
  @behaviour Tejente.Knowledge.Secrets.Domain.SecretCipher

  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def available?(scope), do: Env.net(scope).vault_key != false

  @impl true
  def seal(scope, id, text) do
    case Env.net(scope).vault_key do
      false -> {:error, :no_key}
      key -> {:ok, %{ciphertext: mask(key, scope, id, text), iv: :binary.copy(<<0>>, 12)}}
    end
  end

  @impl true
  def open(scope, id, ciphertext, _iv) do
    case Env.net(scope).vault_key do
      false ->
        {:error, :no_key}

      key ->
        case mask(key, scope, id, ciphertext) do
          <<"ok:", text::binary>> -> {:ok, text}
          _ -> {:error, :cannot_open}
        end
    end
  end

  # a keyed XOR: applying it to a text gives bytes that are not it, and applying it to those gives it back
  defp mask(key, scope, id, data) do
    plain? = not match?(<<0xA5, _::binary>>, data)
    body = if plain?, do: "ok:" <> data, else: binary_part(data, 1, byte_size(data) - 1)
    stream = stream("#{inspect(key)}|#{scope.network_id}|#{id}", byte_size(body))
    masked = :crypto.exor(body, stream)
    if plain?, do: <<0xA5>> <> masked, else: masked
  end

  defp stream(seed, size) do
    1..(div(size, 32) + 1)
    |> Enum.map_join(&:crypto.hash(:sha256, "#{seed}|#{&1}"))
    |> binary_part(0, size)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.FollowStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Follows.Domain.FollowStore
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).follows, id)

  @impl true
  def find(r, recipient, workflow_id),
    do: r |> all() |> Enum.find(&(&1.recipient == recipient and &1.workflow_id == workflow_id))

  @impl true
  def for_recipient(r, recipient), do: r |> all() |> Enum.filter(&(&1.recipient == recipient))

  @impl true
  def for_area(r, area), do: r |> all() |> Enum.filter(&(&1.area == area))

  @impl true
  def all(r), do: OMap.values(Env.db(r).follows)

  @impl true
  def save(tx, follow),
    do: Env.update_db(tx, &%{&1 | follows: OMap.put(&1.follows, follow.id, follow)})

  @impl true
  def remove(tx, id),
    do:
      Env.update_db(tx, fn db ->
        %{
          db
          | follows: OMap.delete(db.follows, id),
            follow_mail: Enum.reject(db.follow_mail, &(&1.follow_id == id))
        }
      end)

  @impl true
  def remove_for_recipient(tx, recipient) do
    tx |> for_recipient(recipient) |> Enum.each(&remove(tx, &1.id))
    Env.update_db(tx, &drop_log(&1, fn row -> row.recipient == recipient end))
  end

  @impl true
  def record_mail(tx, recipient, at, over_limit?),
    do:
      Env.update_db(tx, fn db ->
        row = %{recipient: recipient, sent_at: at, over_limit: over_limit?}
        %{db | follow_mail_log: db.follow_mail_log ++ [row]}
      end)

  @impl true
  def mails_since(r, recipient, since) do
    for row <- Env.db(r).follow_mail_log,
        row.recipient == recipient and DateTime.after?(row.sent_at, since),
        do: row.over_limit
  end

  defp drop_log(db, drop?), do: %{db | follow_mail_log: Enum.reject(db.follow_mail_log, drop?)}

  @impl true
  def enqueue(tx, item),
    do:
      Env.update_db(tx, fn db ->
        if Enum.any?(db.follow_mail, &same?(&1, item)) do
          db
        else
          seq = Enum.reduce(db.follow_mail, 0, &max(&1.seq, &2)) + 1
          row = Map.merge(item, %{seq: seq, sent_at: nil, tried_at: nil})
          %{db | follow_mail: db.follow_mail ++ [row]}
        end
      end)

  defp same?(a, b), do: a.follow_id == b.follow_id and a.event_id == b.event_id

  defp unsent(r), do: Enum.filter(Env.db(r).follow_mail, &is_nil(&1.sent_at))

  @impl true
  def waiting_recipients(r, limit, since, per_hour) do
    held? = fn recipient ->
      mails = mails_since(r, recipient, since)
      length(mails) >= per_hour and true in mails
    end

    r
    |> unsent()
    |> Enum.reject(&held?.(&1.recipient))
    |> Enum.group_by(& &1.recipient)
    |> Enum.sort_by(fn {_, rows} ->
      tried = rows |> Enum.map(& &1.tried_at) |> Enum.reject(&is_nil/1)
      # never tried first, then the least recently tried; then the oldest
      {if(tried == [],
         do: 0,
         else: tried |> Enum.map(&DateTime.to_unix(&1, :microsecond)) |> Enum.max()
       ), rows |> Enum.map(& &1.seq) |> Enum.min()}
    end)
    |> Enum.take(limit)
    |> Enum.map(&elem(&1, 0))
  end

  @impl true
  def waiting(r, recipient, limit),
    do:
      r
      |> unsent()
      |> Enum.filter(&(&1.recipient == recipient))
      |> Enum.sort_by(&{&1.tried_at && DateTime.to_unix(&1.tried_at, :microsecond), &1.seq}, fn
        {nil, a}, {nil, b} -> a <= b
        {nil, _}, _ -> true
        _, {nil, _} -> false
        a, b -> a <= b
      end)
      |> Enum.take(limit)

  @impl true
  def waiting?(r, follow_id), do: Enum.any?(unsent(r), &(&1.follow_id == follow_id))

  @impl true
  def mark_sent(tx, seqs, at), do: mark(tx, seqs, %{sent_at: at})

  @impl true
  def mark_tried(tx, seqs, at), do: mark(tx, seqs, %{tried_at: at})

  defp mark(tx, seqs, fields),
    do:
      Env.update_db(tx, fn db ->
        rows = Enum.map(db.follow_mail, &if(&1.seq in seqs, do: Map.merge(&1, fields), else: &1))
        %{db | follow_mail: rows}
      end)

  @impl true
  def drop(tx, seqs),
    do:
      Env.update_db(
        tx,
        &%{&1 | follow_mail: Enum.reject(&1.follow_mail, fn row -> row.seq in seqs end)}
      )

  @impl true
  def purge(tx, before),
    do:
      Env.update_db(tx, fn db ->
        kept = Enum.filter(db.follow_mail, &DateTime.after?(&1.queued_at, before))
        drop_log(%{db | follow_mail: kept}, &(not DateTime.after?(&1.sent_at, before)))
      end)

  @impl true
  def isolated(tx, about, fun) do
    snapshot = Env.db(tx)

    try do
      fun.()
    rescue
      exception ->
        Env.update_db(tx, fn _ -> snapshot end)
        require Logger

        Logger.warning(
          "workflow subscriptions not looked up: #{inspect(exception.__struct__)} (#{about})"
        )
    end

    :ok
  end
end

defmodule Tejente.Knowledge.Test.InMemory.BrokenFollowStore do
  @moduledoc "A store whose lookup fails, to check that a case moves on anyway."
  alias Tejente.Knowledge.Test.InMemory.FollowStore

  def for_area(_reader, _area), do: raise("broken")
  defdelegate isolated(tx, about, fun), to: FollowStore
end

defmodule Tejente.Knowledge.Test.InMemory.FormStore do
  @moduledoc false
  @behaviour Tejente.Knowledge.Forms.Domain.FormStore

  alias Tejente.Knowledge.Forms.Domain.Form
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def get(r, id), do: OMap.get(Env.db(r).forms, id)

  @impl true
  def list(r, filter) do
    Env.db(r).forms
    |> OMap.values()
    |> Enum.filter(
      &(within?(filter[:areas], &1.area) and within?(filter[:states], &1.state) and
          within?(filter[:ids], &1.id))
    )
  end

  @impl true
  def save(tx, form) do
    # the unique index `forms_one_published_per_area` of the table
    if Form.holding?(form) and
         Enum.any?(
           list(tx, %{areas: [form.area], states: Form.holding_states()}),
           &(&1.id != form.id)
         ),
       do: raise("forms_one_published_per_area: the area has a published or paused form")

    Env.update_db(tx, &%{&1 | forms: OMap.put(&1.forms, form.id, form)})
  end

  @impl true
  def get_version(r, form_id, number), do: OMap.get(Env.db(r).form_versions, {form_id, number})

  @impl true
  def versions(r, form_id) do
    Env.db(r).form_versions
    |> OMap.values()
    |> Enum.filter(&(&1.form_id == form_id))
    |> Enum.sort_by(& &1.number)
  end

  @impl true
  def save_version(tx, v),
    do:
      Env.update_db(
        tx,
        &%{&1 | form_versions: OMap.put(&1.form_versions, {v.form_id, v.number}, v)}
      )

  @impl true
  def get_submission(r, id), do: OMap.get(Env.db(r).form_submissions, id)

  @impl true
  def submission_of_case(r, case_id),
    do:
      Env.db(r).form_submissions
      |> OMap.values()
      |> Enum.find(&(&1.case_id == case_id and case_id != nil))

  @impl true
  def code_taken?(r, form_id, code),
    do:
      Env.db(r).form_submissions
      |> OMap.values()
      |> Enum.any?(&(&1.form_id == form_id and &1.case_code == code))

  @impl true
  def list_submissions(r, page) do
    Env.db(r).form_submissions
    |> OMap.values()
    |> Enum.with_index(1)
    |> Enum.map(fn {s, seq} -> %{seq: seq, submission: s} end)
    |> Enum.filter(&paged?(&1, page))
    |> Enum.reverse()
    |> Enum.take(page.limit)
  end

  defp paged?(%{seq: seq, submission: s}, page) do
    s.form_id == page.form_id and within?(page[:states], s.state) and
      (is_nil(page[:origin]) or s.origin == page.origin) and
      (is_nil(page[:link]) or s.link_id == page.link) and
      dated?(s.submitted_at, page[:since], page[:until]) and
      (is_nil(page[:before]) or seq < page.before)
  end

  defp dated?(at, since, until),
    do:
      (is_nil(since) or DateTime.compare(at, since) != :lt) and
        (is_nil(until) or DateTime.compare(at, until) != :gt)

  @impl true
  def save_submission(tx, s),
    do: Env.update_db(tx, &%{&1 | form_submissions: OMap.put(&1.form_submissions, s.id, s)})

  @impl true
  def waiting(r, filter) do
    Env.db(r).form_submissions
    |> OMap.values()
    |> Enum.filter(
      &(&1.state == :received and within?(filter[:areas], &1.area) and
          within?(filter[:ids], &1.form_id))
    )
    |> Enum.group_by(&{&1.form_id, &1.area})
    |> Enum.map(fn {{form_id, area}, group} ->
      since = group |> Enum.map(& &1.submitted_at) |> Enum.min(DateTime)
      %{form_id: form_id, area: area, count: length(group), since: since}
    end)
  end

  @impl true
  def count_held(r, area),
    do:
      Env.db(r).form_submissions
      |> OMap.values()
      |> Enum.count(&(&1.area == area and &1.data != nil))

  @impl true
  def unpurged_spam(r, marked_by) do
    Env.db(r).form_submissions
    |> OMap.values()
    |> Enum.filter(
      &(&1.state == :spam and &1.data != nil and DateTime.compare(&1.spam_at, marked_by) != :gt)
    )
    |> Enum.sort_by(& &1.spam_at, DateTime)
    |> Enum.take(500)
  end

  @impl true
  def day(r, form_id, date),
    do:
      Map.get(Env.db(r).form_days, {form_id, date}, %{
        sent: 0,
        told_near: false,
        told_full: false
      })

  @impl true
  def save_day(tx, form_id, date, day),
    do: Env.update_db(tx, &%{&1 | form_days: Map.put(&1.form_days, {form_id, date}, day)})

  @impl true
  def get_link(r, id), do: OMap.get(Env.db(r).form_links, id)

  @impl true
  def find_link(r, hash),
    do: Env.db(r).form_links |> OMap.values() |> Enum.find(&(&1.token_hash == hash))

  @impl true
  def list_links(r, form_id),
    do: Env.db(r).form_links |> OMap.values() |> Enum.filter(&(&1.form_id == form_id))

  @impl true
  def save_link(tx, link),
    do: Env.update_db(tx, &%{&1 | form_links: OMap.put(&1.form_links, link.id, link)})

  @impl true
  def link_day(r, link_id, date),
    do:
      Map.get(Env.db(r).form_link_days, {link_id, date}, %{
        sent: 0,
        told_near: false,
        told_full: false
      })

  @impl true
  def link_days(r, link_ids, date) do
    days = Env.db(r).form_link_days
    for id <- link_ids, day = days[{id, date}], into: %{}, do: {id, day}
  end

  @impl true
  def save_link_day(tx, link_id, date, day),
    do:
      Env.update_db(
        tx,
        &%{&1 | form_link_days: Map.put(&1.form_link_days, {link_id, date}, day)}
      )

  defp within?(nil, _value), do: true
  defp within?(values, value), do: value in values
end

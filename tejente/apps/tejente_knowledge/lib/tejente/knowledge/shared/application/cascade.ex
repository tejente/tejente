defmodule Tejente.Knowledge.Shared.Application.Cascade do
  @moduledoc """
  Suspicion cascade and the locking it needs. A cascade
  can cross areas, so it runs under the locks of every area it touches (ADR-005).
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Domain.{Notices, SuspicionCause}

  @cascade_links [:depends_on, :uses]

  defmodule ScopeChangedError do
    @moduledoc "The set of areas touched by a cascade changed while acquiring locks. The caller retries."
    defexception message: "Cascade scope changed while locking; retry"
  end

  defp dependent_claims(d, root, reader) do
    nodes =
      d.graph.walk(reader, root, %{
        direction: :down,
        depth: d.config.max_cascade_depth,
        types: @cascade_links
      })

    # Nodes that are not claims (projects, clients) are traced but hold no state.
    d.claims.get_many(reader, Enum.map(nodes, & &1.node))
  end

  @doc """
  Runs `work.(tx, locked)` in one transaction holding the lock of `area`, of
  `extra_areas` and of every area where the dependents of the cascade roots live.
  """
  def with_lock(d, area, cascade_roots, work, extra_areas \\ []),
    do: with_lock_reading(d, area, fn -> {List.wrap(cascade_roots), extra_areas} end, work)

  @doc """
  `with_lock/5` for a set that may change while it waits for the locks: `read.()` answers
  `{cascade_roots, extra_areas}` and is asked again on each try.
  """
  def with_lock_reading(d, area, read, work), do: attempt_lock(d, area, read, work, 0)

  defp attempt_lock(d, area, read, work, attempt) do
    {roots, extra_areas} = read.()
    dependents = Enum.flat_map(roots, &dependent_claims(d, &1, d.scope))
    locked = MapSet.new([area | extra_areas] ++ Enum.map(dependents, & &1.area))

    try do
      d.uow.in_areas(d.scope, MapSet.to_list(locked), &work.(&1, locked))
    rescue
      e in ScopeChangedError ->
        if attempt < d.config.max_lock_retries,
          do: attempt_lock(d, area, read, work, attempt + 1),
          else: reraise(e, __STACKTRACE__)
    end
  end

  @doc """
  The claims the cascade of `root` reaches, under the locks it needs: who asks before saving something of one
  of them passes them on to `mark_suspect/5`, so that both speak of the same ones.
  """
  def dependents(d, tx, root, locked) do
    claims = dependent_claims(d, root, tx)
    if Enum.any?(claims, &(not MapSet.member?(locked, &1.area))), do: raise(ScopeChangedError)
    claims
  end

  @doc "Every claim downstream of `root` becomes suspect with this cause. Owners get one digest each."
  def mark_dependents_suspect(ctx, tx, root, locked, origin, ref \\ nil),
    do: propagate_cause(ctx, tx, root.id, SuspicionCause.new(root.id, origin, ref), locked)

  @doc "`mark_dependents_suspect/6` over the `claims` that `dependents/4` answered."
  def mark_suspect(ctx, tx, root, claims, origin),
    do: add_cause(ctx, tx, claims, SuspicionCause.new(root.id, origin, nil))

  @doc "Adds `cause` to every claim downstream of `start` (which may differ from the cause's root, e.g. on `link`)."
  def propagate_cause(%Context{deps: d} = ctx, tx, start, cause, locked),
    do: add_cause(ctx, tx, dependents(d, tx, start, locked), cause)

  defp add_cause(%Context{deps: d} = ctx, tx, claims, cause) do
    for claim <- claims,
        next = Claim.add_suspicion(claim, cause),
        next !== claim do
      :ok = d.claims.save(tx, next)

      ev =
        Context.emit(ctx, tx, "ClaimMarkedSuspect", "claim:#{claim.id}", claim.area, %{
          cause: cause
        })

      Context.notify(
        ctx,
        tx,
        claim.owner,
        ev,
        "#{claim.id} needs review: it depends on #{cause.root}, which #{Notices.what_happened(cause.origin)}"
      )

      claim.id
    end
  end

  @doc "Removes the matching causes from every claim downstream of `root`."
  def clear_dependents(%Context{deps: d} = ctx, tx, root, locked, match),
    do: clear_claims(ctx, tx, dependents(d, tx, root, locked), match)

  @doc "`clear_dependents/5` over `claims` read in `tx`, of areas already locked. Answers who changed."
  def clear_claims(%Context{deps: d} = ctx, tx, claims, match) do
    for claim <- claims,
        next = Claim.clear_suspicion(claim, match),
        next !== claim do
      :ok = d.claims.save(tx, next)
      removed = Enum.filter(claim.suspicion_causes, match)

      Context.emit(ctx, tx, "SuspicionCleared", "claim:#{claim.id}", claim.area, %{
        removed: removed,
        state: next.state
      })

      claim.id
    end
  end

  @doc "Causes `to` passes on to what depends on it: its own, plus one for being expired or disputed."
  def causes_of(d, to, reader) do
    own = to.suspicion_causes
    expiry = if to.state == :expired, do: [SuspicionCause.new(to.id, :expiry)], else: []

    dispute =
      if to.state == :disputed do
        open = d.disputes.find_open_involving(reader, to.id) |> List.first()
        [SuspicionCause.new(to.id, :dispute, open && open.id)]
      else
        []
      end

    Enum.reduce(own ++ expiry ++ dispute, [], fn c, acc ->
      if Enum.any?(acc, &SuspicionCause.same?(&1, c)), do: acc, else: acc ++ [c]
    end)
  end

  @doc """
  Passes the causes of `to` on to the claim `from_id`, notifies its owner and propagates them to
  what depends on it. `Link` and `Publish` (the links an ingest suggested, IN16) use it.
  """
  def inherit(d, tx, ctx, from_id, to, locked),
    do: d |> inherit_reaching(tx, ctx, from_id, to, locked) |> elem(0)

  @doc "`inherit/6`, answering also the ids of the claims that were marked: `{causes, ids}`."
  def inherit_reaching(d, tx, ctx, from_id, to, locked) do
    case causes_of(d, to, tx) do
      [] ->
        {[], []}

      causes ->
        before = Context.must_claim(d, from_id, tx)
        after_ = Enum.reduce(causes, before, &Claim.add_suspicion(&2, &1))

        if after_ !== before do
          :ok = d.claims.save(tx, after_)

          ev =
            Context.emit(ctx, tx, "ClaimMarkedSuspect", "claim:#{from_id}", before.area, %{
              causes: causes,
              via: to.id
            })

          described = Enum.map_join(causes, "; ", &Notices.describe_cause/1)

          Context.notify(
            ctx,
            tx,
            before.owner,
            ev,
            "#{from_id} now depends on #{to.id}, which is not clean: #{described}"
          )
        end

        below = Enum.flat_map(causes, &propagate_cause(ctx, tx, from_id, &1, locked))

        inherited =
          Enum.filter(
            after_.suspicion_causes,
            fn c -> Enum.any?(causes, &SuspicionCause.same?(&1, c)) end
          )

        {inherited, if(after_ !== before, do: [from_id | below], else: below)}
    end
  end
end

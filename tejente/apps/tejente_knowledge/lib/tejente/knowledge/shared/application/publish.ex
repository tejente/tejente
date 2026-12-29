defmodule Tejente.Knowledge.Shared.Application.Publish do
  @moduledoc """
  Publication shared by `propose` (open areas) and `decide(approve)`. Must run inside `Cascade.with_lock/5`,
  with the cascade root locked for changes and, for the links it creates, what `link_scope/2` answers.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Routing}
  alias Tejente.Knowledge.Shared.Domain.TtlPolicy

  # A pending link is a bare claim id (always `depends_on`, as `link_to` and the map store it) or a
  # typed `%{to, type}` suggested by an ingest (IN15). Both shapes are stored and read as they are.
  @pending_types [:depends_on, :uses, :applies]
  # The links that pass the doubt of one end to the other.
  @doubt_types [:depends_on, :uses]
  # The states in which the other end of a link of the same import can be when the second is published.
  @link_ends [:active, :suspect, :disputed, :expired, :historical]

  @doc """
  What publishing `candidate` needs locked besides its area, for the links it will create:
  `{cascade_roots, areas}`, the claims whose dependents may take a doubt and the areas of the other ends
  of its import, which may have been moved. Read with no lock, so ask it on each try
  (`Cascade.with_lock_reading/4`): another end may be published meanwhile. With no such link, both are empty.
  """
  def link_scope(_d, %{kind: kind}) when kind in [:change, :move], do: {[], []}

  def link_scope(d, candidate) do
    imported = imported_links(d, d.scope, candidate)

    pending =
      for link <- candidate.pending_links || [],
          match?(%{type: type} when type in @doubt_types, pending_edge(candidate, link)),
          do: candidate.id

    froms = for {%{type: type}, from, _to} <- imported, type in @doubt_types, do: from.id
    areas = for {_link, from, to} <- imported, claim <- [from, to], do: claim.area

    {Enum.uniq(pending ++ froms), Enum.uniq(areas)}
  end

  @doc """
  Publishes `candidate` and answers `{published, report}`: `report.suspect` holds the ids of the claims
  it made suspect (but itself) and `report.gaps` the gaps it answered, each with its area and how many
  people who asked are told. Neither is filtered by what anyone sees: the caller does.
  """
  def publish_candidate(%Context{deps: d} = ctx, tx, candidate, area, locked, opts) do
    now = Context.now(d)

    valid_until =
      opts[:valid_until] || candidate.valid_until ||
        TtlPolicy.default_valid_until(area.policy, now, candidate.tags || [])

    {published, suspect} =
      case candidate.kind do
        :change ->
          publish_change(ctx, tx, candidate, area, locked, now, valid_until, opts[:vector])

        :move ->
          {publish_move(ctx, tx, candidate, area, opts[:reason]), []}

        _ ->
          publish_claim(ctx, tx, candidate, area, locked, now, valid_until, opts[:vector])
      end

    gaps = resolve_linked_gaps(ctx, tx, candidate.id, published.id)
    suspect = suspect |> Enum.uniq() |> List.delete(published.id)
    {published, %{suspect: suspect, gaps: gaps}}
  end

  defp publish_change(
         %Context{deps: d} = ctx,
         tx,
         candidate,
         area,
         locked,
         now,
         valid_until,
         vector
       ) do
    target = Context.must_claim(d, candidate.about, tx)

    published = %{
      Context.ok!(Claim.apply_change(target, candidate, now, valid_until))
      | tags: candidate.tags || target.tags
    }

    :ok = d.claims.save(tx, published)
    :ok = d.claims.save(tx, Context.ok!(Claim.absorb(candidate, target.id)))
    Context.index_claim(d, tx, published, vector)

    Context.emit(ctx, tx, "VersionApproved", "claim:#{target.id}", area.id, %{
      version: published.version,
      previous_text: target.text,
      candidate: candidate.id
    })

    suspect =
      Cascade.mark_dependents_suspect(
        ctx,
        tx,
        published,
        locked,
        :change,
        "v#{published.version}"
      )

    {published, suspect}
  end

  # The claim changes house (request 11): same id, text, source, links, subscriptions and state; the
  # area, the owner and the version are the new ones. Nothing is re-embedded and nothing becomes
  # suspect: the content did not change. Both areas are locked by the caller.
  defp publish_move(%Context{deps: d} = ctx, tx, candidate, area, reason) do
    target = Context.must_claim(d, candidate.about, tx)
    from = target.area
    moved = Context.ok!(Claim.move(target, area.id, area.owner))

    :ok = d.claims.save(tx, moved)
    :ok = d.claims.save(tx, Context.ok!(Claim.absorb(candidate, target.id)))
    :ok = d.vectors.set_area(tx, moved.id, area.id, moved.version)
    :ok = d.lexical.set_area(tx, moved.id, area.id, moved.version)
    carry_questions(d, target, moved)

    ev =
      Context.emit(ctx, tx, "ClaimMoved", "claim:#{moved.id}", area.id, %{
        from: from,
        to: area.id,
        version: moved.version,
        candidate: candidate.id,
        reason: reason
      })

    Routing.route_to_area(ctx, tx, ev, moved, from)
    moved
  end

  # The phrasings cached for the old version are still the claim's own.
  defp carry_questions(d, target, moved) do
    case d.questions.get(d.scope, target.id, target.version) do
      questions when is_list(questions) and questions != [] ->
        d.questions.save(d.scope, moved.id, moved.version, questions)

      _ ->
        :ok
    end
  end

  defp publish_claim(
         %Context{deps: d} = ctx,
         tx,
         candidate,
         area,
         locked,
         now,
         valid_until,
         vector
       ) do
    published = Context.ok!(Claim.publish(candidate, now, valid_until))
    :ok = d.claims.save(tx, published)
    Context.index_claim(d, tx, published, vector)

    ev =
      Context.emit(ctx, tx, "ClaimPublished", "claim:#{published.id}", area.id, %{
        kind: published.kind
      })

    Routing.route_to_query_subscribers(ctx, tx, ev, published, vector)

    pending =
      for link <- published.pending_links || [],
          edge = pending_edge(published, link),
          publishable_link?(ctx, tx, published, edge),
          id <- add_link(ctx, tx, area, locked, edge),
          do: id

    imported = import_links(ctx, tx, area, locked, published)

    if published.kind == :translation,
      do:
        add_link(ctx, tx, area, locked, %{
          from: published.id,
          to: published.about,
          type: :translates
        })

    {published, pending ++ imported}
  end

  defp pending_edge(from, %{to: to, type: type}) when is_binary(to),
    do: %{from: from.id, to: to, type: type}

  defp pending_edge(from, to) when is_binary(to), do: %{from: from.id, to: to, type: :depends_on}
  defp pending_edge(_from, _other), do: nil

  # Re-checked at approval, when the world may have moved since the link was suggested (L7): the
  # target must be active and visible to whoever proposed, and a `depends_on` must close no cycle.
  # A link that fails is skipped; it never fails the approval.
  defp publishable_link?(_ctx, _tx, _from, nil), do: false

  defp publishable_link?(%Context{deps: d}, tx, from, edge) do
    with true <- edge.type in @pending_types and edge.to != from.id,
         %Claim{} = target <- d.claims.get(tx, edge.to),
         true <- target.state not in [:proposed, :rejected, :archived],
         {:ok, actor} <- d.access.resolve(d.scope, from.author),
         true <- Context.can_see?(d, actor, target) do
      edge.type != :depends_on or not d.graph.has_path?(tx, edge.to, from.id, [:depends_on])
    else
      _ -> false
    end
  end

  # Links an ingest suggested between two claims of the same import wait in its job, by the `ref` of
  # each proposal. The edge is created when the second end is published (L6): if either is rejected
  # it never is. The same checks as any pending link apply (L7).
  defp import_links(%Context{deps: d} = ctx, tx, area, locked, published) do
    for {link, from, to} <- imported_links(d, tx, published),
        edge = %{from: from.id, to: to.id, type: link.type},
        publishable_link?(ctx, tx, from, edge),
        not d.graph.exists?(tx, edge),
        id <- add_link(ctx, tx, area, locked, edge),
        do: id
  end

  # The links of the import that name `claim`, taken as published, and whose other end already is:
  # `{link, from, to}`.
  defp imported_links(d, reader, %{import: %{job: job_id, ref: ref}} = claim)
       when is_binary(job_id) and is_binary(ref) do
    with %{links: [_ | _] = links} = job <- d.imports.get(reader, job_id),
         mine when mine != [] <- Enum.filter(links, &(ref in [&1.from, &1.to])) do
      by_ref =
        d.claims.list(reader, %{source_location: job.location, states: @link_ends})
        |> Enum.filter(&(&1.import && &1.import[:job] == job_id && &1.import[:ref]))
        |> Map.new(&{&1.import[:ref], &1})
        |> Map.put(ref, claim)

      for link <- mine,
          from = by_ref[link.from],
          to = by_ref[link.to],
          do: {link, from, to}
    else
      _ -> []
    end
  end

  defp imported_links(_d, _reader, _claim), do: []

  # A link to a claim that is not clean passes its doubt on to the new one, as `Link` does (IN16).
  defp add_link(%Context{deps: d} = ctx, tx, area, locked, edge) do
    :ok = d.graph.add(tx, edge)
    Context.emit(ctx, tx, "LinkCreated", "claim:#{edge.from}", area.id, edge)

    if edge.type in @doubt_types do
      # `from` is saved if it takes a doubt: an end moved or published after the look is not held yet
      from = Context.must_claim(d, edge.from, tx)
      if not MapSet.member?(locked, from.area), do: raise(Cascade.ScopeChangedError)
      to = Context.must_claim(d, edge.to, tx)
      d |> Cascade.inherit_reaching(tx, ctx, edge.from, to, locked) |> elem(1)
    else
      []
    end
  end

  defp resolve_linked_gaps(%Context{deps: d} = ctx, tx, candidate, answer) do
    for gap <- d.gaps.list(tx, %{proposal: candidate, states: [:proposed]}) do
      :ok = d.gaps.save(tx, %{gap | state: :resolved, proposal: answer})
      ev = Context.emit(ctx, tx, "GapResolved", "gap:#{gap.id}", gap.area, %{answer: answer})

      for requester <- gap.requesters,
          do:
            Context.notify(
              ctx,
              tx,
              requester,
              ev,
              "Your question \"#{gap.question}\" now has an answer: #{answer}"
            )

      %{id: gap.id, area: gap.area, told: gap.requesters |> Enum.uniq() |> length()}
    end
  end
end

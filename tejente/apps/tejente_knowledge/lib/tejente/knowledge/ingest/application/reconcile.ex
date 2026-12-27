defmodule Tejente.Knowledge.Ingest.Application.Reconcile do
  @moduledoc """
  What each candidate of a segment is: a proposal, a repetition of one of this import (IN21) or a duplicate of an
  active claim (IN2).
  """
  alias Tejente.Knowledge.Ingest.Application.{Excerpts, Repeats}
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Domain.Facts

  # Each candidate is, in this order: one the segment had already proposed when it is run again, a
  # repetition of a proposal of this import (IN21), a duplicate of an active claim (IN2), or a proposal.
  # A repetition keeps how many times its excerpt had already been taken for the same claim, so that
  # each is cited at its own place.
  def reconcile(d, segment, candidates, vectors, known, counts) do
    {slots, unsaid} = slots(d, segment, known, Enum.zip(candidates, vectors))

    acc = %{pending: [], joins: [], counts: counts, known: known, seen: %{}}

    acc =
      [candidates, vectors, slots]
      |> Enum.zip()
      |> Enum.reduce(acc, fn
        {c, vector, {n, {:same, claim}}}, acc ->
          replayed(segment, n, c, vector, claim, acc)

        {c, vector, {n, taken}}, acc ->
          sort(d, segment, n, c, vector, taken, acc)
      end)

    # What the answer no longer says is still a proposal of the job: counted, cited by the excerpt it
    # keeps and linked like the rest.
    acc =
      Enum.reduce(unsaid, acc, fn {n, {claim, vector}}, acc ->
        c = %{text: claim.text, excerpt: claim.source[:excerpt]}
        replayed(segment, n, c, vector, claim, acc)
      end)

    {acc.pending, acc.joins, acc.counts, acc.known}
  end

  # What each candidate of a segment is to what a run of it that did not finish had proposed: that
  # claim (`{:same, claim}`), when it has its text or, failing that, repeats it, wherever it was, since
  # the model may answer otherwise; in the place of a stored claim without being one (`:taken`); or free
  # (nil). The request of a taken number answers with the claim stored under it, so another text there
  # is not proposed (EV12), nor ever taken for that claim. With it, the claims no candidate is.
  defp slots(d, %{job: job, index: index}, known, rows) do
    stored = stored(known, index)

    # the identical text first, so that other words never take the claim it is
    {same, left} =
      Enum.map_reduce(rows, stored, fn {c, _vector}, left ->
        case Enum.find(left, fn {_n, {claim, _}} -> claim.text == String.trim(c.text) end) do
          nil -> {nil, left}
          {n, {claim, _}} -> {{n, {:same, claim}}, Map.delete(left, n)}
        end
      end)

    {found, unsaid} =
      same
      |> Enum.zip(rows)
      |> Enum.map_reduce(left, fn
        {nil, {c, vector}}, left -> rephrased(d, known, c[:area] || job.area, c, vector, left)
        {slot, _row}, left -> {slot, left}
      end)

    slots =
      found
      |> Enum.with_index()
      |> Enum.map(fn
        {nil, n} -> {n, if(stored[n], do: :taken)}
        {slot, _n} -> slot
      end)

    {slots, Enum.sort_by(unsaid, &elem(&1, 0))}
  end

  # The closest of the stored claims not replayed yet that the candidate repeats. Only the first
  # candidate to say a claim is it: the next ones are repetitions.
  defp rephrased(d, known, area, c, vector, left) do
    close =
      for {n, {claim, _}} <- Enum.sort_by(left, &elem(&1, 0)),
          score = Repeats.closeness(d, known, claim.import.ref, area, c.text, vector),
          do: {score, n, claim}

    case Enum.max_by(close, &elem(&1, 0), fn -> nil end) do
      nil -> {nil, left}
      {_score, n, claim} -> {{n, {:same, claim}}, Map.delete(left, n)}
    end
  end

  # by number, the claims a run of segment `index` that did not finish had proposed
  defp stored(known, index) do
    for {ref, found} <- known.replays, String.starts_with?(ref, "#{index}:"), into: %{} do
      {number(ref), found}
    end
  end

  def replays?(known, index), do: stored(known, index) != %{}

  defp number(ref), do: ref |> String.split(":") |> List.last() |> String.to_integer()

  # The stored claim is what is proposed again: with its text and its excerpt.
  defp replayed(%{job: job, index: index}, n, c, vector, claim, acc) do
    c = %{c | text: claim.text, excerpt: claim.source[:excerpt] || c.excerpt}

    reconciliation =
      cond do
        claim.kind == :change -> :updates
        claim.area != job.area -> :deviated
        true -> :new
      end

    entry = %{
      index: index,
      n: n,
      c: c,
      vector: vector,
      target: claim.area,
      nearest: claim.about && %{id: claim.about},
      reconciliation: reconciliation
    }

    %{acc | pending: acc.pending ++ [entry], seen: took(acc.seen, Repeats.ref(entry), c)}
  end

  defp sort(d, %{job: job} = segment, n, c, vector, taken, acc) do
    target = c[:area] || job.area

    case repetition(d, job, acc.known, target, c, vector) do
      nil ->
        case classify(d, segment, n, c, vector, acc.counts) do
          {:duplicate, counts} ->
            %{acc | counts: counts}

          {:new, entry} when is_nil(taken) ->
            %{
              acc
              | pending: acc.pending ++ [entry],
                known: Repeats.add(acc.known, Repeats.ref(entry), target, c.text, vector),
                seen: took(acc.seen, Repeats.ref(entry), c)
            }

          # another text than the one stored under its number
          {:new, _entry} ->
            update_in(acc.counts.dropped, &(&1 + 1))
        end

      into ->
        nth = Map.get(acc.seen, {into, Excerpts.normalize(c.excerpt)}, 0)
        repeat = %{n: n, c: c, vector: vector, into: into, nth: nth, taken: taken == :taken}
        %{acc | joins: acc.joins ++ [repeat], seen: took(acc.seen, into, c)}
    end
  end

  # A `pre_extracted` import is sent claim by claim: each is proposed. An excerpt with data the area
  # forbids is not added to anything: the claim goes its own way and `propose` refuses it.
  defp repetition(_d, %{mode: :pre_extracted}, _known, _target, _c, _vector), do: nil

  defp repetition(d, job, known, target, c, vector) do
    forbidden = Context.must_area(d, target).policy.forbidden_data

    if d.forbidden.detect("#{c.text}\n#{c.excerpt}", forbidden) == [],
      do: Repeats.match(d, job, known, target, c.text, vector)
  end

  defp took(seen, ref, %{excerpt: excerpt}) when is_binary(excerpt),
    do: Map.update(seen, {ref, Excerpts.normalize(excerpt)}, 1, &(&1 + 1))

  defp took(seen, _ref, _c), do: seen

  def classify(d, segment, n, c, vector, counts) do
    %{actor: actor, job: job, index: index} = segment
    target = c[:area] || job.area
    similar = similar_active(d, actor, target, vector)

    if Enum.any?(
         similar,
         &(&1.score >= d.config.duplicate_threshold and Facts.same?(&1.text, c.text))
       ) do
      {:duplicate, %{counts | duplicates: counts.duplicates + 1}}
    else
      # A near copy with other figures or negations is an update, not a duplicate (ADR-028).
      nearest = List.first(similar)

      near =
        nearest && nearest.score >= min(d.config.update_threshold, d.config.duplicate_threshold)

      reconciliation =
        cond do
          c[:area] -> :deviated
          near -> :updates
          true -> :new
        end

      entry = %{
        index: index,
        n: n,
        c: c,
        vector: vector,
        target: target,
        nearest: nearest,
        reconciliation: reconciliation
      }

      {:new, entry}
    end
  end

  # Active claims of the area that the importer can see, most similar first.
  defp similar_active(d, actor, area, vector) do
    hits = d.vectors.nearest(d.scope, vector, 5, %{areas: [area], kinds: [:claim]})
    claims = d.claims.get_many(d.scope, Enum.map(hits, & &1.id)) |> Map.new(&{&1.id, &1})

    for hit <- hits,
        c = claims[hit.id],
        c && c.kind == :claim && c.state == :active && Context.can_see?(d, actor, c),
        do: %{id: hit.id, score: hit.score, text: c.text}
  end
end

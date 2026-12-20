defmodule Tejente.Knowledge.Search.Application.Explore do
  @moduledoc """
  explore: suggests questions instead of answers (ADR-014). Modes:

  - `:answerable` — questions the network already answers well (LLM + round trip)
  - `:likely_gaps` — questions it should answer and cannot (deterministic
    signals; saved as predicted gaps)
  - `:popular` — what people ask most, and the real gaps with most requesters
  - `:for_me` — the above, limited to the actor's areas and ranked by closeness
    to `context`
  - `:to_review` — not questions but what the actor has pending to decide (ADR-025)

  `cmd`: `mode`, `areas`, `context` (role or project in plain words, for
  `:for_me`), `limit` (1–20, default 5) and, for `:to_review` only, `list` and `cursor`
  (see `ReviewQueue`).

  Returns `{:ok, %{items, degraded}}` (plus `review` for `:to_review`); each item
  carries `question`, `answerable`, `reason` and, when known, `claim_id`,
  `gap_id`, `gap_kind` and `area`. `degraded` is true when the language model
  was unavailable and `:answerable` could not be completed.
  """
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.Prompts.InverseQuestions

  alias Tejente.Knowledge.Shared.Application.{
    Answers,
    AskLlm,
    Context,
    Deps,
    PredictGap,
    ReviewQueue
  }

  alias Tejente.Knowledge.Shared.Domain.{DomainError, SameQuestion}

  @window_days 30
  @checked_groups 50
  @half_life_days 14
  @round_trip_top 3
  @day_ms 86_400_000

  def window_days, do: @window_days

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> explore(d, actor_id, cmd) end)

  defp explore(d, actor_id, cmd) do
    limit = cmd[:limit] || 5

    # only the review queue is a list to walk (PG1): the other modes are a sample
    max = if cmd[:mode] == :to_review, do: 100, else: 20

    if not is_integer(limit) or limit < 1 or limit > max,
      do: Context.fail!(:invalid_input, "limit must be between 1 and #{max}")

    if cmd[:mode] != :to_review and (cmd[:cursor] || cmd[:list]),
      do: Context.fail!(:invalid_input, "cursor and list are only for mode to_review")

    actor = Context.resolve!(d, actor_id)
    mode(cmd[:mode], d, actor, cmd, scoped_areas(d, actor, cmd[:areas]), limit)
  end

  defp scoped_areas(d, actor, wanted) do
    visible = visible_areas(d, actor)
    visible_ids = Enum.map(visible, & &1.id)

    for a <- wanted || [],
        a not in visible_ids,
        do: Context.fail!(:not_found, "Area #{a} not found")

    if wanted in [nil, []], do: visible, else: Enum.filter(visible, &(&1.id in wanted))
  end

  defp mode(:answerable, d, actor, _cmd, areas, limit),
    do: finish(answerable(d, actor, areas, limit), limit)

  defp mode(:likely_gaps, d, actor, _cmd, areas, limit) do
    # a suspended network is read-only: suggestions are not saved as predicted gaps
    items = likely_gaps(d, actor, areas, limit, Context.writable?(d))
    weak = weak_questions(d, actor, areas, limit)

    finish(%{items: items, degraded: false, weak_questions: weak}, limit)
  end

  # Read-only: the owner's inbox shows the weak questions without writing anything.
  # Not reachable from MCP, which keeps its four modes.
  defp mode(:weak, d, actor, _cmd, areas, limit),
    do: finish(%{items: weak_questions(d, actor, areas, limit), degraded: false}, limit)

  defp mode(:popular, d, actor, _cmd, areas, limit),
    do: finish(%{items: popular(d, actor, areas, limit), degraded: false}, limit)

  defp mode(:for_me, d, actor, cmd, areas, limit), do: for_me(d, actor, cmd, areas, limit)

  defp mode(:to_review, d, actor, cmd, areas, limit) do
    page = Map.take(cmd, [:list, :cursor])
    review = ReviewQueue.build(d, actor, areas, limit, page)
    %{items: [], degraded: false, review: review}
  end

  defp mode(other, _d, _actor, _cmd, _areas, _limit),
    do: Context.fail!(:invalid_input, "Unknown mode #{inspect(other)}")

  defp finish(r, limit) do
    base = %{items: r.items |> Enum.take(limit) |> Enum.map(&strip/1), degraded: r.degraded}

    case r[:weak_questions] do
      nil -> base
      weak -> Map.put(base, :weak_questions, weak)
    end
  end

  defp strip(item), do: item |> Map.drop([:weight, :vector]) |> Context.compact()

  # ───────────────────────── answerable ─────────────────────────

  defp answerable(d, actor, areas, limit) do
    claims =
      for a <- areas,
          c <- d.claims.list(d.scope, %{area: a.id, states: [:active]}),
          c.kind == :claim and Context.can_see?(d, actor, c),
          do: c

    # Rank by recent use (with decay) and by how many claims depend on each one.
    usage = signals(d, actor)
    now = Context.now(d)
    unread = Context.unread_areas(d, actor)

    candidates =
      claims
      |> Enum.map(&{&1, usage_score(&1, usage, now) + 0.5 * dependents(d, &1, unread)})
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.take(limit * 3)

    {questions, degraded} = questions_for(d, Enum.map(candidates, &elem(&1, 0)))

    # Round trip: keep a question only if search returns its claim in the top results.
    items =
      candidates
      |> Stream.filter(fn {c, _} -> questions[c.id] end)
      |> Stream.filter(fn {c, _} -> round_trip?(d, actor, questions[c.id], c.id) end)
      |> Stream.map(fn {c, score} ->
        %{
          question: questions[c.id],
          answerable: true,
          claim_id: c.id,
          area: c.area,
          reason: "the network answers this",
          weight: score
        }
      end)
      |> Enum.take(limit)

    %{items: items, degraded: degraded}
  end

  defp usage_score(c, usage, now),
    do:
      usage |> Enum.filter(&(c.id in &1.result_ids)) |> Enum.map(&decay(&1.at, now)) |> Enum.sum()

  defp dependents(d, c, unread) do
    walk = %{direction: :down, depth: 1, types: [:depends_on, :uses], except_areas: unread}
    length(d.graph.walk(d.scope, c.id, walk))
  end

  # Questions: from the cache, else one batched LLM call.
  defp questions_for(d, claims) do
    {cached, missing} =
      Enum.reduce(claims, {%{}, []}, fn c, {cached, missing} ->
        case d.questions.get(d.scope, c.id, c.version) do
          nil -> {cached, missing ++ [c]}
          [] -> {cached, missing ++ [c]}
          # The first phrasing is the one this screen shows (ADR-039 keeps up to three).
          [question | _] -> {Map.put(cached, c.id, question), missing}
        end
      end)

    if missing == [] do
      {cached, false}
    else
      generated =
        AskLlm.ask(d, InverseQuestions, %{
          claims: Enum.map(missing, &%{id: &1.id, text: &1.text})
        })

      questions = Enum.reduce(missing, cached, &store_question(d, generated, &1, &2))
      {questions, generated == nil}
    end
  end

  defp store_question(_d, nil, _c, acc), do: acc

  defp store_question(d, generated, c, acc) do
    case generated[c.id] do
      nil ->
        acc

      q ->
        :ok = d.questions.save(d.scope, c.id, c.version, [q])
        Map.put(acc, c.id, q)
    end
  end

  defp round_trip?(d, actor, question, claim_id) do
    r = Search.retrieve(d, actor, %{question: question, limit: @round_trip_top})
    Enum.any?(r.results, &(&1.id == claim_id))
  end

  # ───────────────────────── likely_gaps ─────────────────────────

  defp likely_gaps(d, actor, areas, limit, persist) do
    ids = MapSet.new(areas, & &1.id)
    now = Context.now(d)

    items =
      failed_searches(d, actor, ids, now) ++ obsolete(d, actor, areas)

    # Signal 3: low density. Areas with fewer than half the median of active claims.
    counts =
      Map.new(areas, fn a ->
        claims = d.claims.list(d.scope, %{area: a.id, states: [:active]})
        {a.id, Enum.count(claims, &Context.can_see?(d, actor, &1))}
      end)

    sorted = counts |> Map.values() |> Enum.sort()
    median = if sorted == [], do: 0, else: Enum.at(sorted, div(length(sorted), 2))

    items =
      Enum.map(items, fn item ->
        if item[:area] && Map.get(counts, item.area, 0) < median / 2,
          do: %{item | reason: item.reason <> "; the area has few active claims"},
          else: item
      end)

    top = items |> Enum.sort_by(& &1.weight, :desc) |> Enum.take(limit)
    if persist, do: save_as_predicted(d, actor, top), else: top
  end

  # Signal 1: searches that found nothing at all, grouped by meaning (ADR-036).
  # A single vague question is not a gap: it needs repetition or a second actor.
  defp failed_searches(d, actor, ids, now) do
    failed =
      d |> signals(actor) |> Enum.filter(&(outcome(&1) == :none and in_areas?(&1, ids)))

    for group <- cluster(failed, d.config.gap_similarity, d.config.same_question_similarity),
        repeated?(group, d.config.gap_min_repeats),
        not answered_since?(d, actor, group) do
      group_areas = group |> Enum.flat_map(&(&1[:areas] || [])) |> Enum.uniq()

      %{
        question: representative(group),
        answerable: false,
        vector: hd(group).vector,
        area: suggested_area(d, group, group_areas),
        reason:
          "#{length(group)} search(es) without an active answer in the last #{@window_days} days",
        weight: group |> Enum.map(&decay(&1.at, now)) |> Enum.sum()
      }
    end
  end

  # A predicted gap belongs to the owner who can decide it (ADR-038): the only
  # area the searches asked for, else the area of the closest claim they found.
  # That owner is who weighs covering the question against dismissing it; leaving
  # it unassigned makes `decide close_gap` answer `gap_unassigned` first.
  defp suggested_area(d, group, requested) do
    case Enum.uniq(requested) do
      [area] -> area
      [] -> area_of_closest_claim(d, group)
      _ -> nil
    end
  end

  # The latest search of the group, its best result: the claim that came closest
  # without being an answer.
  defp area_of_closest_claim(d, group) do
    with [id | _] <- latest(group)[:result_ids] || [],
         %{area: area} when is_binary(area) <- d.claims.get(d.scope, id) do
      area
    else
      _ -> nil
    end
  end

  # Answered since: a claim published after the search settles it. Restricted
  # searches stay in their areas.
  defp answered_since?(d, actor, group) do
    group_areas = group |> Enum.flat_map(&(&1[:areas] || [])) |> Enum.uniq()
    searched = if Enum.all?(group, &(&1[:areas] not in [nil, []])), do: group_areas
    Answers.answering_claim(d, actor, hd(group).vector, searched) != nil
  end

  # Signal 2: obsolescence. Expired and suspect claims the actor can see.
  defp obsolete(d, actor, areas) do
    for a <- areas,
        c <- d.claims.list(d.scope, %{area: a.id, states: [:expired, :suspect]}),
        c.kind == :claim and Context.can_see?(d, actor, c) do
      %{
        question: ~s(Is this still valid: "#{c.text}"?),
        answerable: false,
        area: a.id,
        claim_id: c.id,
        weight: 0.5,
        reason:
          if(c.state == :expired,
            do: "expired on #{Context.day(c.valid_until, "?")}",
            else: "suspect: something it depends on changed"
          )
      }
    end
  end

  # Each suggestion becomes a predicted gap, unless a similar gap already exists (ADR-008).
  defp save_as_predicted(d, actor, items) do
    to_embed = Enum.reject(items, & &1[:vector])

    vectors =
      if to_embed == [],
        do: [],
        else: Context.embed!(d, Enum.map(to_embed, & &1.question), :query)

    embedded = Map.new(Enum.zip(Enum.map(to_embed, & &1.question), vectors))
    items = Enum.map(items, &Map.put(&1, :vector, &1[:vector] || embedded[&1.question]))
    ctx = Context.new(d, actor)

    items
    |> Enum.map(&PredictGap.save_one(d, ctx, &1, for: actor))
    |> Enum.reject(& &1[:suppressed])
  end

  # Weak: the network found something but it was not an answer (ADR-036). This is
  # a redaction signal for the owner, never a gap.
  defp weak_questions(d, actor, areas, limit) do
    ids = MapSet.new(areas, & &1.id)
    now = Context.now(d)

    entries =
      d
      |> signals(actor)
      |> Enum.filter(&(outcome(&1) == :weak and in_areas?(&1, ids)))

    for group <- cluster(entries, d.config.gap_similarity, d.config.same_question_similarity),
        # A claim may answer it now, with these words or with a phrasing it was indexed with.
        not answered_since?(d, actor, group) do
      latest = latest(group)
      candidate = candidate(d, actor, latest)

      %{
        question: representative(group),
        answerable: false,
        weak: true,
        claim_id: candidate[:id],
        claim_text: candidate[:text],
        area: if(length(group) == 1, do: latest[:areas] && List.first(latest[:areas])),
        reason: "found something, not an answer; add wording that names it",
        weight: group |> Enum.map(&decay(&1.at, now)) |> Enum.sum()
      }
    end
    |> Enum.sort_by(& &1.weight, :desc)
    |> Enum.take(limit)
    |> Enum.map(&strip/1)
  end

  # The closest candidate a weak search already returned, when the actor can see it.
  defp candidate(d, actor, entry) do
    (entry[:candidates] || [])
    |> Enum.find_value(fn c ->
      id = c[:id] || c["id"]
      claim = id && d.claims.get(d.scope, id)

      if claim && claim.kind == :claim && claim.state == :active &&
           Context.can_see?(d, actor, claim),
         do: %{id: claim.id, text: claim.text}
    end) || %{}
  end

  defp popular(d, actor, areas, limit) do
    ids = MapSet.new(areas, & &1.id)
    now = Context.now(d)
    model = d.embedder.model(d.scope)

    real =
      for a <- areas,
          g <- d.gaps.list(d.scope, %{area: a.id, states: [:open, :proposed]}),
          g.kind == :real,
          do: g

    gaps =
      Enum.map(real, fn g ->
        %{
          question: g.question,
          answerable: false,
          gap_id: g.id,
          gap_kind: :real,
          area: g.area,
          reason: "asked by #{g.count} people",
          weight: length(g.roles) * 1000 + g.count
        }
      end)

    comparable = Enum.filter(real, &(&1.vector_model == model))
    entries = d |> recent_usage() |> Enum.filter(&in_areas?(&1, ids))
    groups = cluster(entries, d.config.gap_similarity, d.config.same_question_similarity)

    groups =
      if partial?(d, actor),
        do: shown_groups(d, actor, groups, now),
        else: Enum.map(groups, &{&1, nil})

    asked =
      for {group, answered} <- groups,
          # the gap already represents it
          not Enum.any?(
            comparable,
            &same_asked?(
              &1,
              hd(group),
              d.config.gap_similarity,
              d.config.same_question_similarity
            )
          ) do
        latest = latest(group)

        %{
          question: representative(group),
          answerable: answered || latest.answered,
          reason: "asked #{length(group)} time(s) in the last #{@window_days} days",
          weight: group |> Enum.map(&decay(&1.at, now)) |> Enum.sum()
        }
      end

    (gaps ++ asked) |> Enum.sort_by(& &1.weight, :desc) |> Enum.take(limit)
  end

  defp latest(group),
    do: Enum.reduce(group, fn y, x -> if DateTime.compare(y.at, x.at) == :gt, do: y, else: x end)

  # ───────────────────────── for_me ─────────────────────────

  defp for_me(d, actor, cmd, areas, limit) do
    mine =
      Enum.filter(areas, &(&1.owner in actor.roles or (&1.steward && &1.steward in actor.roles)))

    scope = if mine == [], do: areas, else: mine

    a = answerable(d, actor, scope, limit)
    lists = [a.items, popular(d, actor, scope, limit), likely_gaps(d, actor, scope, limit, false)]
    merged = interleave(lists, limit)
    context = String.trim(cmd[:context] || "")

    merged =
      if context != "" and merged != [] do
        [profile | vectors] =
          Context.embed!(d, [context | Enum.map(merged, & &1.question)], :query)

        merged
        |> Enum.zip(vectors)
        |> Enum.map(fn {m, v} -> %{m | weight: dot(profile, v)} end)
        |> Enum.sort_by(& &1.weight, :desc)
      else
        merged
      end

    %{items: merged |> Enum.take(limit) |> Enum.map(&strip/1), degraded: a.degraded}
  end

  # Interleave the lists, dropping repeated questions.
  defp interleave(lists, limit) do
    {merged, _seen} =
      for i <- 0..(limit - 1)//1,
          list <- lists,
          item = Enum.at(list, i),
          reduce: {[], MapSet.new()} do
        {merged, seen} ->
          key = String.downcase(item.question)

          if MapSet.member?(seen, key),
            do: {merged, seen},
            else: {merged ++ [item], MapSet.put(seen, key)}
      end

    merged
  end

  # ───────────────────────── helpers ─────────────────────────

  defp visible_areas(d, actor) do
    for a <- d.areas.tree(d.scope, nil),
        Context.can_see?(d, actor, %{
          area: a.id,
          context: [],
          visibility: a.policy.default_visibility
        }),
        do: a
  end

  # Vectors of another embedding model are dropped: they cannot be compared (ADR-019).
  defp recent_usage(d) do
    from = DateTime.add(Context.now(d), -@window_days * @day_ms, :millisecond)
    model = d.embedder.model(d.scope)

    d.usage.list(d.scope, %{from: from})
    |> Enum.filter(&((&1[:kind] || :search) == :search))
    |> Enum.map(&if(&1[:vector_model] == model, do: &1, else: Map.put(&1, :vector, nil)))
  end

  # What the stored searches of others say (their outcome, what they found) was decided with what their
  # authors read. Who does not read every area takes such signals from their own searches only (ADR-071).
  defp signals(d, actor) do
    entries = recent_usage(d)

    if partial?(d, actor),
      do: Enum.filter(entries, &(&1[:actor] == actor.id)),
      else: entries
  end

  defp partial?(d, actor), do: Context.readable_areas(d, actor) != nil

  # The groups of asked questions a partial reader is shown, each with whether it is answered for them: a
  # question of others only when the network answers it for this reader. It is decided with what they read
  # and nothing else, once per group, heaviest first and for at most #{@checked_groups} groups, so its cost
  # does not grow with the log. Of the rest, only their own searches stay.
  defp shown_groups(d, actor, groups, now) do
    groups
    |> Enum.sort_by(&{-weight(&1, now), representative(&1)})
    |> Enum.map_reduce(@checked_groups, fn group, left ->
      {own, others} = Enum.split_with(group, &(&1[:actor] == actor.id))

      cond do
        others == [] -> {{own, nil}, left}
        left == 0 -> {{own, nil}, 0}
        answers?(d, actor, group) -> {{group, true}, left - 1}
        true -> {{own, nil}, left - 1}
      end
    end)
    |> elem(0)
    |> Enum.reject(fn {group, _} -> group == [] end)
  end

  defp answers?(d, actor, group) do
    entry = latest(group)
    Answers.answering_claim(d, actor, entry.vector, entry[:areas]) != nil
  end

  defp weight(group, now), do: group |> Enum.map(&decay(&1.at, now)) |> Enum.sum()

  # A search restricted to areas counts only if it touched one of them; an
  # unrestricted one counts everywhere.
  defp in_areas?(e, ids),
    do: e[:areas] in [nil, []] or Enum.any?(e.areas, &MapSet.member?(ids, &1))

  # Entries written before ADR-036 carry only `answered`; they keep their old meaning.
  defp outcome(e) do
    case e[:outcome] do
      nil -> if e[:answered], do: :answered, else: :none
      outcome -> outcome
    end
  end

  # One vague question is not a gap: the same question twice, or two people.
  defp repeated?(group, min_repeats) do
    length(group) >= min_repeats or
      group |> Enum.map(& &1[:actor]) |> Enum.uniq() |> length() >= 2
  end

  defp decay(at, now),
    do: :math.pow(0.5, DateTime.diff(now, at, :millisecond) / @day_ms / @half_life_days)

  defp dot(a, b), do: Enum.zip_reduce(a, b, 0, fn x, y, acc -> acc + x * y end)

  # Similar in meaning and asking for the same thing (ADR-029), or the same thing
  # in another language (ADR-036).
  defp same_asked?(a, b, threshold, same_threshold),
    do:
      dot(a.vector, b.vector) >= threshold and
        SameQuestion.same?(a.question, b.question, {a.vector, b.vector}, same_threshold)

  # Greedy grouping: an entry joins the first group whose seed asks the same.
  defp cluster(entries, threshold, same_threshold) do
    entries
    |> Enum.filter(& &1[:vector])
    |> Enum.sort_by(& &1.at, {:desc, DateTime})
    |> Enum.reduce([], fn e, groups ->
      case Enum.find_index(groups, &same_asked?(hd(&1), e, threshold, same_threshold)) do
        nil -> groups ++ [[e]]
        i -> List.update_at(groups, i, &(&1 ++ [e]))
      end
    end)
  end

  # The most repeated wording in a group; ties go to the most recent.
  defp representative(group) do
    group
    |> Enum.map(& &1.question)
    |> Enum.reduce([], fn q, acc ->
      case List.keyfind(acc, q, 0) do
        nil -> acc ++ [{q, 1}]
        {^q, n} -> List.keyreplace(acc, q, 0, {q, n + 1})
      end
    end)
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> hd()
    |> elem(0)
  end
end

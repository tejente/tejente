defmodule Tejente.Knowledge.Search.Application.Search do
  @moduledoc """
  search: find claims that answer a question, with their state, owner and
  validity (ADR-007). Hybrid retrieval (meaning +
  terms) fused by reciprocal rank. Never hides a claim because it is expired,
  suspect or disputed: it marks it. Never returns what the actor cannot see.

  `cmd` (snake_case): `question`, `areas`, `scope`,
  `states` (default active, suspect, disputed, expired), `include_historical`
  and `limit` (1–50, default 10).

  Returns `{:ok, %{answered, outcome, results}}` (plus `guidance` when it does not
  answer, in English), or `{:error, %DomainError{}}`. Each
  result carries `id`, `text`, `type`, `state`, `owner`, `area`, `scope`,
  `valid_until`, `source` (`location`, `excerpt`), `pointer`, `notice` (why it
  is not plainly active; the agent must pass it on), `score` and `matched_by`. A
  pointer result also carries `instruction`, in English, telling the agent to read its
  locator instead of answering with its text (ADR-040). A claim linked to pointers the actor sees also carries
  `pointers` (at most 5, PT20): where the live data is and how to get there, never the data.

  `opts`: `record: false` for a lookup that is not a question to the network, such as choosing the
  target of a link on the map: it is not usage, so it neither counts nor predicts gaps.
  `entities: false` leaves out the notice of entities (the caller does not read them); otherwise, when the
  question names entities the actor sees (by name, alias or external identifier, compared as folded words,
  with no model), the answer carries `entities` (at most 3: id, name, type, area and what hangs on each) and
  `entities_guidance`. They are a notice apart: never in `results`, and they change neither `outcome` nor the
  gaps. `related: true` (Explorar, VF2) also answers `related: %{documents, works}`: the documents whose
  text or title come close to the question and the standing work about it. Agents do not ask for it.

  `doors` (DS2, DS4, ADR-068): when nothing the actor can read answers the question and a claim of a
  `discoverable` area it cannot read would have been the answer for an actor who could read it (the same
  retrieval fused the same way, the same `states` and `scope`, the same cut at `limit`, `active` and at
  `answer_threshold` by meaning), the answer carries one door per such area — the area, its description
  when it has one, its owner, `visibility: "discoverable"` and a fixed notice — plus a `guidance` that
  offers to leave a gap for that owner or to ask for access. A door is never in `results`, changes neither
  `answered` nor `outcome` and is not a gap; it carries nothing of the knowledge it points at.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Documents.Application.{Evidence, ListDocuments}
  alias Tejente.Knowledge.Entities.Application.Nodes
  alias Tejente.Knowledge.Pointers.Application.Answers
  alias Tejente.Knowledge.Search.Application.Doors
  alias Tejente.Knowledge.Search.Domain.Door
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, PredictGap}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Notices, Words}
  alias Tejente.Knowledge.Work.Domain.Work

  @state_weight %{active: 1, suspect: 0.8, disputed: 0.8, expired: 0.3, historical: 0.5}
  @overfetch 5
  @evidence_limit 5
  @related 5
  @work_notice "Trabajo abierto sobre esto: algo que alguien tiene que hacer, no conocimiento. " <>
                 "No lo cites como lo que la empresa afirma."

  @spec run(Deps.t(), String.t(), map(), map()) ::
          {:ok, %{answered: boolean(), results: [map()]}} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> search(d, actor_id, cmd, opts) end)

  defp search(d, actor_id, cmd, opts) do
    record? = Map.get(opts, :record, true)
    actor = Context.resolve!(d, actor_id)
    r = retrieve(d, actor, cmd)

    if record?, do: record(d, actor, cmd, r)
    evidence = Deps.reading(d, fn -> evidence(d, actor, cmd, r) end)
    if record?, do: register_gap(d, actor, cmd, r, evidence)

    # What is left only reads, after the writes of the usage and of the gap: one transaction (PF41).
    Deps.reading(d, fn -> dress(d, actor, cmd, opts, r, evidence) end)
  end

  defp dress(d, actor, cmd, opts, r, evidence) do
    doors = doors(d, actor, cmd, r)

    %{answered: r.answered, outcome: r.outcome, results: with_pointers(d, actor, r.results)}
    |> put_evidence(evidence)
    |> put_open_work(open_work(d, actor, r.results))
    |> put_doors(doors)
    |> put_guidance(r.outcome, evidence, doors)
    |> put_entities(d, actor, r, opts)
    |> put_related(d, actor, cmd, r, opts[:related])
    |> put_indexing(d)
  end

  # just imported: what is not indexed yet is not found (ADR-158)
  defp put_indexing(response, d) do
    case d.network_status.indexing(d.scope) do
      nil -> response
      pending -> Map.put(response, :indexing, pending)
    end
  end

  # DS2, DS4: only when nothing the actor can read answers, and only for a claim that would have been an
  # answer for them: the same retrieval, the same states and scope, the same cut at `limit`, `active` and
  # at `answer_threshold` by meaning.
  @doc "The doors of a question, given what `assess/3` decided of it (DS2, DS4): none when it is answered."
  def doors(_d, _actor, _cmd, %{outcome: :answered}), do: []

  def doors(d, actor, cmd, r) do
    case Doors.areas(d, actor, cmd[:areas]) do
      [] ->
        []

      areas ->
        d
        |> would_answer(cmd, r, Enum.map(areas, & &1.id))
        |> Enum.filter(fn {claim, meaning} ->
          claim.state == :active and meaning >= d.config.answer_threshold
        end)
        |> Enum.map(fn {claim, _meaning} -> claim.area end)
        |> then(&Door.of(areas, &1))
    end
  end

  defp put_doors(response, []), do: response
  defp put_doors(response, doors), do: Map.put(response, :doors, doors)

  # The pointers of the claims found (PT20): only the linked ones carry the key; the rest are as they were.
  defp with_pointers(d, actor, results) do
    pointers = Answers.for_claims(d, actor, Enum.map(results, & &1.id))

    Enum.map(results, fn result ->
      case pointers[result.id] do
        nil -> result
        list -> Map.put(result, :pointers, list)
      end
    end)
  end

  # The entities the question names, apart and labelled (SPRINT-022): never in `results`, never a gap.
  @entities_guidance "These entities are named in the question: read each card with entity get (id) for everything " <>
                       "that hangs on it. They are not an answer and not knowledge: do not cite them as what the company affirms."
  defp put_entities(response, _d, _actor, _r, %{entities: false}), do: response

  defp put_entities(response, d, actor, r, _opts) do
    case Nodes.named_in(d, actor, r.question) do
      [] ->
        response

      entities ->
        Map.merge(response, %{entities: entities, entities_guidance: @entities_guidance})
    end
  end

  defp put_related(response, d, actor, cmd, r, true) do
    words = significant(r.question)

    Map.put(response, :related, %{
      documents: related_documents(d, actor, cmd, r, words),
      works: related_works(d, actor, r.results, words)
    })
  end

  defp put_related(response, _d, _actor, _cmd, _r, _), do: response

  # The words that carry the question, shortened so that a plural finds its singular.
  @stopwords ~w(what which when where does with that this have como para cual cuando donde sobre esta este cuanto quien)
  defp significant(question) do
    for word <- Words.split(question),
        String.length(word) >= 4 and word not in @stopwords,
        do: String.slice(word, 0, max(4, String.length(word) - 2))
  end

  defp related_documents(d, actor, cmd, r, words) do
    close =
      for e <- Evidence.answering(d, actor, r.vector, cmd[:areas], @related),
          do: %{id: e.document.id, title: e.document.title, area: e.document.area}

    # by title, file name and tags only: a long description would push the title matches out
    by_words = %{keywords: words, match: :any, without_description: true, limit: @related}

    named =
      with [_ | _] <- words,
           {:ok, %{documents: docs}} <- ListDocuments.run(d, actor.id, by_words) do
        Enum.map(docs, &%{id: &1.document_id, title: &1.title, area: &1.area})
      else
        _ -> []
      end

    (close ++ named) |> Enum.uniq_by(& &1.id) |> Enum.take(@related)
  end

  # Linked to a claim that was found, or with the words of the question: most words first.
  defp related_works(d, actor, results, words) do
    claims = MapSet.new(results, & &1.id)

    # the title is part of the answer: the words are read also when the question has none to compare them with
    d.work.list_rows(d.scope, %{states: Work.standing(), words?: true})
    |> Enum.filter(&Context.can_see_area?(d, actor, &1.area))
    |> Enum.map(&{relevance(&1, claims, words), &1})
    |> Enum.filter(fn {score, _} -> score > 0 end)
    |> Enum.sort_by(fn {score, work} -> {-score, work.id} end)
    |> Enum.take(@related)
    |> Enum.map(fn {_, work} -> Map.take(work, [:id, :title, :area, :state, :due_at]) end)
  end

  defp relevance(work, claims, words) do
    haystack = Words.normalize("#{work.title} #{work.description}")
    linked = Enum.count(work.links, &(&1.type == :claim and &1.id in claims))
    linked * 10 + Enum.count(words, &String.contains?(haystack, &1))
  end

  # Second floor (request 13, EV6): only when no claim answers, the text of documents that comes
  # closest, labelled as evidence. It never enters `results` and never counts as an answer.
  defp evidence(d, actor, cmd, %{outcome: outcome} = r) when outcome in [:none, :weak],
    do: Evidence.answering(d, actor, r.vector, cmd[:areas], @evidence_limit)

  defp evidence(_d, _actor, _cmd, _r), do: []

  # The work open about the claims returned, apart and labelled: it is not knowledge (WK10, request 17).
  # Never in `results`, only the works of areas the actor sees, at most 5.
  defp open_work(_d, _actor, []), do: []

  defp open_work(d, actor, results) do
    claims = Enum.map(results, & &1.id)

    d.work.list(d.scope, %{states: Work.standing(), claims: claims})
    |> Enum.filter(&Context.can_see_area?(d, actor, &1.area))
    |> Enum.map(&{&1, for(%{type: :claim, id: id} <- &1.links, id in claims, do: id)})
    |> Enum.sort_by(fn {work, _} -> -DateTime.to_unix(work.created_at, :microsecond) end)
    |> Enum.take(5)
    |> Enum.map(fn {work, about} ->
      %{
        kind: "work",
        id: work.id,
        title: work.title,
        state: work.state,
        priority: work.priority,
        area: work.area,
        due_at: work.due_at,
        about: about,
        notice: @work_notice
      }
    end)
  end

  defp put_open_work(response, []), do: response
  defp put_open_work(response, works), do: Map.put(response, :open_work, works)

  defp put_evidence(response, []), do: response
  defp put_evidence(response, evidence), do: Map.put(response, :evidence, evidence)

  # A question nobody can answer becomes work for the owner without anyone calling `report_gap`
  # (request 16, GP1): a predicted gap with who asked, joined by the next person who asks the same.
  # What the network found but could not call an answer (`weak`) stays a redaction signal, never a
  # gap (ADR-036). A document with text for the question says where (GP6); a suspended network and
  # a network with `auto_gaps: false` write nothing.
  defp register_gap(d, actor, cmd, r, evidence) do
    cond do
      not Context.writable?(d) -> :ok
      evidence != [] -> record_gap(d, actor, r, evidence_item(r, hd(evidence)))
      r.outcome == :none and d.config.auto_gaps -> record_gap(d, actor, r, searched_item(cmd, r))
      true -> :ok
    end
  end

  defp record_gap(d, actor, r, item) do
    PredictGap.save_one(
      d,
      Context.new(d, actor),
      Map.merge(item, %{question: r.question, vector: r.vector, requester: true}),
      for: actor
    )

    :ok
  end

  defp evidence_item(_r, best) do
    %{
      area: best.document.area,
      origin: :evidence,
      reason: "a document has text for it (#{best.document.title}), but no claim answers",
      possible_evidence: %{
        fragment_id: best.fragment_id,
        document_id: best.document.id,
        title: best.document.title,
        version: best.document.version,
        position: best.document.position,
        excerpt: String.slice(best.text, 0, 300)
      }
    }
  end

  # The area asked for when it was one, else that of the closest claim the search found.
  defp searched_item(cmd, r) do
    area =
      case cmd[:areas] do
        [only] -> only
        _ -> r.results |> List.first() |> then(&(&1 && &1.area))
      end

    %{area: area, origin: :searched, reason: "searched and not answered"}
  end

  defp record(d, actor, cmd, r) do
    :ok =
      d.usage.record(
        d.scope,
        Map.merge(Context.provenance(d), %{
          at: Context.now(d),
          actor: actor.id,
          question: r.question,
          areas: cmd[:areas],
          answered: r.answered,
          outcome: r.outcome,
          top_score: r.top_score,
          best_score: r.best_candidate,
          candidates: r.candidates,
          result_ids: Enum.map(r.results, & &1.id),
          # which of them answered, so who may not read those does not count the answer (ADR-130)
          answered_by: r.answered_by,
          vector: r.vector,
          vector_model: d.embedder.model(d.scope)
        })
      )
  end

  @doc """
  What an agent must do when the network does not answer a question: the results are the
  closest claims, not an answer. English, imperative: assistants read it. `nil` when the
  network answers.
  """
  @spec guidance_for(atom()) :: String.t() | nil
  def guidance_for(:none) do
    "The network does not know this. Tell the user it is not answered; do not present these " <>
      "results as the answer. If the question matters, record it with report_gap so its owner " <>
      "can cover it." <> who_knows()
  end

  def guidance_for(:weak) do
    "The network found something close but it is not an answer. Say it is not confirmed " <>
      "before using anything from here, and record the question with report_gap if it matters." <>
      who_knows()
  end

  def guidance_for(_outcome), do: nil

  defp who_knows,
    do: " who_knows says whom your user may ask, and prepares the gap with who may know."

  defp put_guidance(response, outcome, evidence, doors) do
    case guidance_for(outcome, doors) do
      nil -> response
      guidance -> Map.put(response, :guidance, guidance <> evidence_guidance(evidence))
    end
  end

  # With doors the network does know something the actor cannot read: never say it does not know.
  defp guidance_for(outcome, []), do: guidance_for(outcome)
  defp guidance_for(:weak, [_ | _]), do: guidance_for(:weak) <> " " <> Door.guidance()
  defp guidance_for(_outcome, [_ | _]), do: Door.guidance() <> who_knows()

  defp evidence_guidance([]), do: ""

  defp evidence_guidance(_evidence) do
    " `evidence` is literal text of documents that nobody has approved: quote it as the text of " <>
      "that document and version, never as what the company affirms. A predicted gap now tells " <>
      "the area's owner that a document has text for this question."
  end

  @doc """
  Search without recording usage, raising `DomainError` on invalid input. Used
  by `explore` for its round-trip check (ADR-014). Returns `question`, `vector`,
  `answered`, `top_score` and `results`.
  """
  def retrieve(%Deps{} = d, actor, cmd) do
    asked = embedded(d, cmd)

    # the question is embedded before: the reads that follow share a transaction (PF41)
    {r, notices} =
      Deps.reading(d, fn ->
        r = assessed(d, actor, cmd, asked)
        {r, notices(d, actor, Enum.map(r.ranked, &elem(&1, 0)))}
      end)

    results =
      Enum.map(r.ranked, fn {c, score} -> hit(c, score, r.fused, notices[c.id]) end)

    r |> Map.drop([:ranked, :fused]) |> Map.put(:results, results)
  end

  @doc """
  What `retrieve/3` decides, before its results are dressed up: the ranked claims as `ranked`
  (`{claim, score}`) with `fused`, and `outcome` and `answered_by`. It asks the stores nothing per claim
  (`who_knows`).
  """
  def assess(%Deps{} = d, actor, cmd) do
    asked = embedded(d, cmd)
    Deps.reading(d, fn -> assessed(d, actor, cmd, asked) end)
  end

  # The question of `cmd`, checked, with its vector: the one call outside the server of a search.
  defp embedded(d, cmd) do
    {question, limit} = validate(cmd)
    [vector] = Context.embed!(d, [question], :query)
    {question, limit, vector}
  end

  defp assessed(d, actor, cmd, {question, limit, vector}) do
    # 1. Two retrievals, 2. reciprocal rank fusion.
    # Only what the actor reads is ranked: a claim they cannot see takes no rank and moves no score.
    areas = Context.readable_areas(d, actor, cmd[:areas])
    {by_meaning, by_terms} = retrievals(d, vector, question, areas, limit)
    ids = Enum.uniq(Enum.map(by_meaning, & &1.id) ++ Enum.map(by_terms, & &1.id))

    seen =
      d.claims.get_many(d.scope, ids)
      |> Enum.filter(&Context.can_see?(d, actor, &1))
      |> Map.new(&{&1.id, &1})

    {by_meaning, fused, ranked} = rank(d, {by_meaning, by_terms}, seen, cmd, limit)
    meaning_score = Map.new(by_meaning, &{&1.id, &1.score})

    # 6. Usage: answered when an active result is close enough in meaning.
    active =
      for {c, _} <- ranked, c.state == :active, do: {c.id, Map.get(meaning_score, c.id, 0)}

    top_score = if active != [], do: active |> Enum.map(&elem(&1, 1)) |> Enum.max()
    answered_by = for {id, score} <- active, score >= d.config.answer_threshold, do: id
    answered = answered_by != []

    # Weak vs none: something was found but it is not an answer (ADR-036). What the actor cannot see does
    # not count (DS5, ADR-068): a question that only lives in an area hidden from them is `none`, exactly
    # as if nothing existed there.
    best_candidate = Enum.max([0.0 | Enum.map(by_meaning, & &1.score)])

    outcome =
      cond do
        answered -> :answered
        best_candidate >= d.config.weak_threshold -> :weak
        true -> :none
      end

    %{
      question: question,
      vector: vector,
      limit: limit,
      answered: answered,
      answered_by: answered_by,
      outcome: outcome,
      top_score: top_score,
      best_candidate: best_candidate,
      candidates: by_meaning |> Enum.take(3) |> Enum.map(&%{id: &1.id, score: &1.score}),
      ranked: ranked,
      fused: fused
    }
  end

  # 3. Fuse what is seen of both retrievals, 4. filter and weight by state, sort and cut.
  defp rank(d, {by_meaning, by_terms}, seen, cmd, limit) do
    by_meaning = Enum.filter(by_meaning, &Map.has_key?(seen, &1.id))
    by_terms = Enum.filter(by_terms, &Map.has_key?(seen, &1.id))
    {fused, order} = fused(d, by_meaning, by_terms)

    ranked =
      order
      |> Enum.reverse()
      |> Enum.map(&Map.fetch!(seen, &1))
      |> cut(fused, states(cmd), cmd, limit, fn _ -> true end)

    {by_meaning, fused, ranked}
  end

  @doc """
  The ids `retrieve/3` would answer to each of `questions` with `limit`, in their order, with the same number
  of reads for one question as for many (`explore answerable`). Nothing is recorded.
  """
  def ranked_ids(%Deps{} = _d, _actor, [], _limit), do: []

  def ranked_ids(%Deps{} = d, actor, questions, limit) do
    cmds = Enum.map(questions, &%{question: &1, limit: limit})
    questions = Enum.map(cmds, &elem(validate(&1), 0))
    vectors = Context.embed!(d, questions, :query)
    areas = Context.readable_areas(d, actor, nil)
    found = retrievals_each(d, vectors, questions, areas, limit)

    ids =
      Enum.uniq(for {meaning, terms} <- found, hit <- meaning ++ terms, do: hit.id)

    seen =
      for c <- d.claims.get_many(d.scope, ids),
          Context.can_see?(d, actor, c),
          into: %{},
          do: {c.id, c}

    for retrieved <- found do
      {_, _, ranked} = rank(d, retrieved, seen, %{}, limit)
      Enum.map(ranked, fn {c, _score} -> c.id end)
    end
  end

  defp validate(cmd) do
    question = String.trim(cmd[:question] || "")
    if question == "", do: Context.fail!(:question_required, "A question is required")
    limit = cmd[:limit] || 10

    if not is_integer(limit) or limit < 1 or limit > 50,
      do: Context.fail!(:invalid_limit, "limit must be between 1 and 50")

    {question, limit}
  end

  defp states(cmd) do
    historical = if cmd[:include_historical], do: [:historical], else: []
    MapSet.new((cmd[:states] || Claim.answer_states()) ++ historical)
  end

  # The two retrievals, over `areas` (nil = every area, [] = none). Aliases are the claim's own phrasings
  # and the words of its source (ADR-039). Shared by `retrieve/3` and by the doors, with their reciprocal
  # rank fusion, so a door is decided on exactly the retrieval a visible answer is decided on (DS4).
  defp retrievals(_d, _vector, _question, [], _limit), do: {[], []}

  defp retrievals(d, vector, question, areas, limit) do
    filter = retrieval_filter(areas)
    k = limit * @overfetch

    {d.vectors.nearest(d.scope, vector, k, filter),
     d.lexical.search(d.scope, question, k, filter)}
  end

  # `retrievals/5` of each question and its vector, in their order.
  defp retrievals_each(_d, vectors, _questions, [], _limit),
    do: Enum.map(vectors, fn _ -> {[], []} end)

  defp retrievals_each(d, vectors, questions, areas, limit) do
    filter = retrieval_filter(areas)
    k = limit * @overfetch

    Enum.zip(
      d.vectors.nearest_each(d.scope, vectors, k, filter),
      d.lexical.search_each(d.scope, questions, k, filter)
    )
  end

  defp retrieval_filter(nil), do: %{kinds: [:claim], origins: [:text, :alias]}

  defp retrieval_filter(areas),
    do: %{kinds: [:claim], areas: areas, origins: [:text, :alias]}

  defp fused(d, by_meaning, by_terms),
    do: d |> fuse({%{}, []}, by_meaning, :meaning) |> then(&fuse(d, &1, by_terms, :terms))

  # What a search ranks: the claims that match the question's states and scope (and that `visible?` lets
  # through), weighted by state, best first and cut at `limit`. The visible search and the doors cut here
  # the same way, so a claim below the cut opens no door.
  defp cut(claims, fused, states, cmd, limit, visible?) do
    claims
    |> Enum.filter(fn c -> matches?(cmd, states, c) and visible?.(c) end)
    |> Enum.map(&{&1, fused[&1.id].rrf * Map.get(@state_weight, &1.state, 0)})
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.take(limit)
  end

  defp matches?(cmd, states, c) do
    c.kind == :claim and MapSet.member?(states, c.state) and
      scope_matches?(c.scope, cmd[:scope])
  end

  # What `answered` would be decided on for an actor who could read `areas`: the ranked claims with the
  # meaning score of each. The doors ask for it (DS4).
  defp would_answer(d, cmd, r, areas) do
    {by_meaning, by_terms} = retrievals(d, r.vector, r.question, areas, r.limit)
    {fused, order} = fused(d, by_meaning, by_terms)
    meaning_score = Map.new(by_meaning, &{&1.id, &1.score})

    d.claims.get_many(d.scope, Enum.reverse(order))
    |> cut(fused, states(cmd), cmd, r.limit, fn _ -> true end)
    |> Enum.map(fn {c, _score} -> {c, Map.get(meaning_score, c.id, 0)} end)
  end

  defp fuse(d, acc, hits, by) do
    hits
    |> Enum.with_index()
    |> Enum.reduce(acc, fn {h, rank}, {fused, order} ->
      {entry, order} =
        case Map.fetch(fused, h.id) do
          {:ok, entry} -> {entry, order}
          :error -> {%{rrf: 0, matched_by: []}, [h.id | order]}
        end

      entry = %{
        entry
        | rrf: entry.rrf + 1 / (d.config.rrf_k + rank + 1),
          matched_by: entry.matched_by ++ [by]
      }

      {Map.put(fused, h.id, entry), order}
    end)
  end

  defp hit(c, score, fused, notice) do
    %{
      id: c.id,
      text: c.text,
      type: c.type,
      state: c.state,
      owner: c.owner,
      area: c.area,
      scope: c.scope,
      valid_until: c.valid_until,
      source: %{location: c.source.location, excerpt: c.source[:excerpt]},
      pointer: c.pointer,
      notice: notice,
      score: score,
      matched_by: fused[c.id].matched_by
    }
    |> put_instruction(c)
  end

  @doc """
  What an agent must do with a result, when the result is not a value: a pointer is live data,
  and its text only says where the value lives. English, imperative: it is read by assistants.
  `nil` for every other claim.
  """
  @spec instruction_for(map()) :: String.t() | nil
  def instruction_for(%{type: :pointer, pointer: %{system: system, locator: locator}})
      when is_binary(system) and is_binary(locator) do
    "Live data: do not answer with this text. Read #{locator} in #{system} " <>
      "before using or reporting the value."
  end

  def instruction_for(%{type: :pointer}) do
    "Live data: do not answer with this text. Read the value in the system it points to " <>
      "before using or reporting it."
  end

  def instruction_for(_claim), do: nil

  defp put_instruction(result, claim) do
    case instruction_for(claim) do
      nil -> result
      instruction -> Map.put(result, :instruction, instruction)
    end
  end

  # A claim without a country or language applies everywhere.
  defp scope_matches?(_claim, nil), do: true

  defp scope_matches?(claim, wanted) do
    claim = claim || %{}

    (!wanted[:country] or !claim[:country] or claim[:country] == wanted[:country]) and
      (!wanted[:language] or !claim[:language] or claim[:language] == wanted[:language])
  end

  @doc "Why a claim is not plainly active (state and suspicion causes), or `nil`; same text as in a search result."
  def notice_for(d, actor, c), do: notices(d, actor, [c])[c.id]

  # `%{claim_id => notice_for/3}`: the open disputes of those in dispute and the roots of every cause are read
  # once for all the claims.
  defp notices(d, actor, claims) do
    disputed = for %{state: :disputed, id: id} <- claims, do: id
    open = d.disputes.find_open_involving_any(d.scope, disputed)

    ids = for c <- claims, cause <- c.suspicion_causes, uniq: true, do: cause.root
    roots = d.claims.get_many(d.scope, ids) |> Map.new(&{&1.id, &1})

    Map.new(claims, fn c ->
      parts =
        state_notice(open, c) ++
          Enum.map(c.suspicion_causes, &cause_notice(d, actor, roots[&1.root], &1))

      {c.id, if(parts != [], do: parts |> Enum.uniq() |> Enum.join("; "))}
    end)
  end

  defp state_notice(open, %{state: :disputed} = c) do
    case Enum.find(open, &(&1.claim == c.id or &1.against == c.id)) do
      nil -> ["disputed"]
      dispute -> ["disputed (#{dispute.type}): #{hd(dispute.reasons)}"]
    end
  end

  defp state_notice(_open, c), do: List.wrap(Claim.state_mark(c))

  # Only explain causes whose root the actor can see.
  defp cause_notice(d, actor, root, cause) do
    if root && Context.can_see?(d, actor, root),
      do: Notices.describe_cause(cause),
      else: Claim.hidden_cause_mark()
  end
end

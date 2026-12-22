defmodule Tejente.Knowledge.Ingest.Application.RunImports do
  @moduledoc """
  run_imports: background process of `ingest` (ADR-015). Processes pending jobs segment by segment: reads and
  segments the document, flags claims from an older version of it, extracts with the model, drops excerpts
  that are not literally in the segment, verifies protected areas, reconciles with visible active claims and
  proposes for review.

  A file that cannot be read says why (ADR-099): when reading it again would end the same way the job
  fails at once, and either way whoever sent it is told when it fails. The pages without text are
  skipped and named in the result of the job and in its notice.

  A claim the document says again is not proposed again: it adds its citation to the first proposal of
  the import (IN21, `Repeats`).

  Safe to re-run: a job resumes from its last saved segment, and proposals use
  deterministic request ids. Returns `{:ok, %{finished, failed, pending}}`.
  """
  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Documents.Application.{IndexFragments, Source}
  alias Tejente.Knowledge.Ingest.Application.Repeats

  alias Tejente.Knowledge.Shared.Application.{
    AskLlm,
    Cascade,
    Context,
    Deps,
    ReadingError,
    SimilarGaps
  }

  alias Tejente.Knowledge.Shared.Application.Prompts.{
    ClaimQuestions,
    ExtractClaims,
    SuggestLinks,
    VerifyClaims
  }

  alias Tejente.Knowledge.Shared.Domain.{DomainError, Facts, SuspicionCause, TargetKind}

  @risk %{deviated: 3, updates: 2, new: 1}

  @spec run(Deps.t(), map()) ::
          {:ok, %{finished: [String.t()], failed: [String.t()], pending: [String.t()]}}
  def run(%Deps{} = d, _opts \\ %{}) do
    result =
      Enum.reduce(d.imports.runnable(d.scope), %{finished: [], failed: [], pending: []}, fn job,
                                                                                            acc ->
        case run_job(d, job) do
          {:finished, id} -> %{acc | finished: acc.finished ++ [id]}
          {:failed, id} -> %{acc | failed: acc.failed ++ [id]}
          {:pending, id} -> %{acc | pending: acc.pending ++ [id]}
        end
      end)

    {:ok, result}
  end

  defp run_job(d, queued) do
    with {:ok, job} <- attempt(queued, fn -> load(d, queued) end),
         d = with_caller(d, job),
         {:ok, known} <- attempt(job, fn -> repeats(d, job, segment_count(job)) end),
         {:ok, job} <- process_segments(d, job, segment_count(job), known),
         {:ok, done} <- attempt(job, fn -> complete(d, job) end) do
      {:finished, done.id}
    else
      {:error, job, error} -> fail(d, job, error)
    end
  end

  # The cost of the model calls of an import is charged to whoever asked for it, even when the
  # job runs minutes later (ADR-048).
  # Every call of the job also says which document, version, job and area it is for (AI7).
  defp with_caller(d, job) do
    caller = %{
      actor: job.actor || "system",
      document_id: job.document_id,
      document_version: job.document_version,
      job_id: job.id,
      area: job.area
    }

    %{d | scope: %{d.scope | caller: caller}}
  end

  # Runs a step; on failure keeps the last saved state of the job.
  defp attempt(job, fun) do
    {:ok, fun.()}
  rescue
    e -> {:error, job, e}
  end

  defp fail(d, job, error) do
    attempts = job.attempts + 1
    failed = permanent?(error) or attempts >= d.config.max_import_attempts

    job = %{
      job
      | attempts: attempts,
        error: Exception.message(error),
        status: if(failed, do: :failed, else: :running)
    }

    if failed and reading?(error),
      do: fail_reading(d, job, error),
      else: save_job(d, job)

    {if(failed, do: :failed, else: :pending), job.id}
  end

  defp permanent?(%DomainError{details: %{reading: :permanent}}), do: true
  defp permanent?(_error), do: false

  defp reading?(%DomainError{details: %{reading: _}}), do: true
  defp reading?(_error), do: false

  # The failed job, its event and the notice to whoever sent the file, in one transaction. The sender may
  # be gone: that is found out without raising, or the job would never be saved and would stop the queue.
  defp fail_reading(d, job, %DomainError{} = error) do
    sender = Context.resolve(d, job.actor)
    ctx = Context.new(d, sender || Context.scheduler())

    failed = %{
      job
      | finished_at: Context.now(d),
        counts: Map.put(job.counts, :failure, failure(error))
    }

    d.uow.in_area(d.scope, job.area, fn tx ->
      :ok = d.imports.save(tx, failed)

      ev =
        Context.emit(ctx, tx, "ImportFailed", "import:#{job.id}", job.area, %{
          reason: Atom.to_string(error.code)
        })

      if sender do
        Context.notify(
          ctx,
          tx,
          job.actor,
          ev,
          "Import of #{job.location} failed: #{error.message}."
        )
      end
    end)
  end

  # What a screen needs to say it in the language of its reader.
  defp failure(%DomainError{code: code, details: details}),
    do: details |> Map.take([:pages, :max]) |> Map.put(:code, code)

  defp segment_count(%{mode: :pre_extracted}), do: 1
  defp segment_count(job), do: length(job.segments)

  defp repeats(_d, job, segments) when job.next_segment >= segments, do: %Repeats{}
  defp repeats(d, job, _segments), do: Repeats.load(d, job)

  defp process_segments(_d, job, segments, _known) when job.next_segment >= segments,
    do: {:ok, job}

  defp process_segments(d, job, segments, known) do
    case attempt(job, fn -> process_segment(d, job, job.next_segment, known) end) do
      {:ok, {counts, links, known}} ->
        job = %{
          job
          | next_segment: job.next_segment + 1,
            counts: counts,
            links: (job.links || []) ++ links,
            status: :running
        }

        save_job(d, job)
        process_segments(d, job, segments, known)

      error ->
        error
    end
  end

  defp save_job(d, job), do: d.uow.in_area(d.scope, job.area, &d.imports.save(&1, job))

  # First run: read and segment the document, and flag claims from an older version of it.
  defp load(_d, %{mode: :pre_extracted} = job), do: job
  defp load(_d, %{segments: segments} = job) when is_list(segments), do: job

  defp load(d, job) do
    {content, media_type} = content_of(d, job)

    {sections, info} = read_sections(d, content, media_type)

    loaded = %{
      job
      | status: :running,
        counts: note_empty_pages(job.counts, info),
        media_type: media_type,
        document_fingerprint: job.document_fingerprint || TargetKind.fingerprint(content),
        segments: segment(sections, d.config.segment_chars)
    }

    flag_changed_source(d, loaded)

    # The literal text stays as evidence next to the claims (request 13). It runs before the job is
    # saved, so a failed embedding retries the whole load.
    IndexFragments.run(d, loaded, loaded.document_version, loaded.segments)
    save_job(d, loaded)
    loaded
  end

  defp read_sections(d, content, media_type) do
    case d.reader.read(content, media_type) do
      {:ok, sections} -> {sections, %{}}
      # the limit of the installation also holds for a file queued before it was lowered
      {:ok, sections, info} -> {sections, within_pages!(d, info)}
      {:error, reason} -> raise ReadingError.new(reason)
    end
  end

  defp within_pages!(d, %{pages: pages} = info) do
    max = d.config.ingest_max_pages
    if pages > max, do: raise(ReadingError.new({:too_many_pages, pages, max}))
    info
  end

  defp note_empty_pages(counts, %{pages_without_text: [_ | _] = pages}),
    do: Map.put(counts, :pages_without_text, pages)

  defp note_empty_pages(counts, _info), do: counts

  defp content_of(d, %{vault_ref: ref} = job) when is_binary(ref) do
    case d.vault.get(d.scope, ref) do
      nil -> raise "Vault file #{ref} is missing"
      stored -> {stored.content, job.media_type || "application/octet-stream"}
    end
  end

  defp content_of(d, job) do
    case d.fetcher.fetch(d.scope, job.location) do
      {:ok, fetched} -> {fetched.content, fetched.media_type}
      {:unreachable, reason} -> raise "Source unreachable: #{reason}"
    end
  end

  @doc """
  Sections split at paragraph boundaries, each piece at most `max` characters. When the reader gives
  pages, consecutive short pages share a piece, and each piece says which text is of which page in
  `parts` (EV10, ADR-098).
  """
  def segment(sections, max) do
    if Enum.any?(sections, & &1[:page]),
      do: segment_pages(sections, max),
      else: Enum.flat_map(sections, &segment_section(&1, max, fn p -> pieces(p, max) end))
  end

  # A page is cut as a section is, but never inside a word, so that an excerpt that runs from one
  # piece into the next is still found. Then the pages are put together up to `max`; a part with a
  # title of its own starts a new piece unless it is the title the piece already has.
  defp segment_pages(sections, max) do
    sections
    |> Enum.flat_map(fn s ->
      s
      |> segment_section(max, &word_pieces(&1, max))
      |> Enum.map(&{&1[:title], %{page: s[:page], text: &1.text}})
    end)
    |> Enum.reduce([], &pack(&1, &2, max))
    |> Enum.reverse()
  end

  defp pack({title, part}, [current | done], max) do
    if (title == nil or title == current[:title]) and
         String.length(current.text) + String.length(part.text) + 2 <= max do
      joined = %{
        current
        | text: current.text <> "\n\n" <> part.text,
          parts: current.parts ++ [part]
      }

      [joined | done]
    else
      [packed(title, part), current | done]
    end
  end

  defp pack({title, part}, [], _max), do: [packed(title, part)]

  defp packed(title, part),
    do: Context.compact(%{title: title, text: part.text, parts: [part]})

  # Linear in the size of the text: the length of the segment being filled is kept, not measured again
  # for every paragraph, and the segments are collected backwards.
  defp segment_section(s, max, cut) do
    {out, current, _length} =
      s.text
      |> String.split(~r/\n\s*\n/)
      |> Enum.flat_map(cut)
      |> Enum.reduce({[], "", 0}, &add_piece(&1, &2, s, max))

    out |> push(current, s) |> Enum.reverse()
  end

  defp add_piece(piece, {out, current, length}, s, max) do
    added = String.length(piece)

    cond do
      current == "" ->
        {out, piece, added}

      length + added + 2 > max ->
        {push(out, current, s), piece, added}

      true ->
        # a "\r" left at the end makes one character with the "\n" after it
        separator = if String.ends_with?(current, "\r"), do: 1, else: 2
        {out, current <> "\n\n" <> piece, length + separator + added}
    end
  end

  defp pieces("", _max), do: []

  defp pieces(para, max),
    do: para |> String.graphemes() |> Enum.chunk_every(max) |> Enum.map(&Enum.join/1)

  defp word_pieces("", _max), do: []

  defp word_pieces(text, max) do
    case split_at_start(text, max, max * 8) do
      {all, ""} ->
        [all]

      {head, tail} ->
        piece = cut_at_word(head, tail)
        # what follows the piece is taken from the text, never copied: `piece` starts it
        taken = byte_size(piece)
        rest = binary_part(text, taken, byte_size(text) - taken)
        [String.trim_trailing(piece) | word_pieces(String.trim_leading(rest), max)]
    end
  end

  # `String.split_at/2` costs as much as what it is given, however early it cuts: it is shown the start of
  # the text only, more of it while the characters there are long.
  defp split_at_start(text, max, bytes) when byte_size(text) <= bytes,
    do: String.split_at(text, max)

  defp split_at_start(text, max, bytes) do
    {head, rest} = String.split_at(binary_part(text, 0, whole_chars(text, bytes)), max)

    # near the end of what was shown the last character could be cut short
    if byte_size(rest) > 64 do
      taken = byte_size(head)
      {head, binary_part(text, taken, byte_size(text) - taken)}
    else
      split_at_start(text, max, bytes * 2)
    end
  end

  # The most bytes up to `bytes` that end between two code points.
  defp whole_chars(text, bytes) do
    if :binary.at(text, bytes) in 0x80..0xBF, do: whole_chars(text, bytes - 1), else: bytes
  end

  # The piece of a text split at the limit into `head` and `tail`: a word the limit falls in is left for
  # the rest, unless the piece is that single word.
  defp cut_at_word(head, tail) do
    with false <- starts_blank?(tail) or Regex.match?(~r/\s\z/u, head),
         [_, piece, _word] <- Regex.run(~r/\A(.*\s)(\S*)\z/us, head),
         false <- String.trim(piece) == "" do
      piece
    else
      _ -> head
    end
  end

  # Only the first character is shown to the pattern: a Unicode pattern checks the whole of what it is
  # given, and the rest of a long text is long.
  defp starts_blank?(<<first::utf8, _::binary>>), do: Regex.match?(~r/\A\s/u, <<first::utf8>>)
  defp starts_blank?(_tail), do: false

  defp push(out, current, s) do
    case String.trim(current) do
      "" -> out
      text -> [Context.compact(%{title: s[:title], text: text}) | out]
    end
  end

  # Claims imported from this location with another document fingerprint become
  # suspect (origin source_changed).
  defp flag_changed_source(d, job) do
    actor = Context.resolve!(d, job.actor)
    ctx = Context.new(d, actor)

    stale =
      d.claims.list(d.scope, %{source_location: job.location, states: [:active, :suspect]})
      |> Enum.filter(fn c ->
        fp = c.source[:document_fingerprint]
        fp && fp != job.document_fingerprint
      end)

    # Whoever imports may only cast doubt on what they can see (ADR-026).
    for c <- stale, Context.can_see?(d, actor, c), do: flag(d, ctx, c, job)
  end

  defp flag(d, ctx, c, job) do
    Cascade.with_lock(d, c.area, c.id, fn tx, locked ->
      fresh = Context.must_claim(d, c.id, tx)
      cause = SuspicionCause.new(c.id, :source_changed)

      unless Enum.any?(
               fresh.suspicion_causes,
               &(&1.root == c.id and &1.origin == :source_changed)
             ) do
        :ok = d.claims.save(tx, Claim.add_suspicion(fresh, cause))
        ev = Context.emit(ctx, tx, "ClaimMarkedSuspect", "claim:#{c.id}", c.area, %{cause: cause})

        Context.notify(
          ctx,
          tx,
          c.owner,
          ev,
          "The source of #{c.id} changed (#{job.location}). Check it or renew it.",
          c.id
        )

        Cascade.mark_dependents_suspect(ctx, tx, fresh, locked, :source_changed)
      end
    end)
  end

  defp process_segment(d, job, index, known) do
    area = Context.must_area(d, job.area)

    {candidates, counts} =
      d |> candidates(job, area, index) |> reject_remnants()

    if candidates == [] and not replays?(known, index) do
      {counts, [], known}
    else
      vectors =
        if candidates == [],
          do: [],
          else: Context.embed!(d, Enum.map(candidates, & &1.text), :document)

      actor = Context.resolve!(d, job.actor)

      # Classify first: the phrasings are generated only for what becomes a proposal (ADR-039).
      segment = %{actor: actor, job: job, index: index}

      {pending, joins, counts, known} = reconcile(d, segment, candidates, vectors, known, counts)

      {counts, links, known} = propose_all(d, segment, pending, counts, known)
      {counts, links, known} = join(d, segment, joins, {counts, links, known})
      {counts, links, known}
    end
  end

  # What becomes a proposal gets its phrasings, its links and its predicted gap. The model calls run
  # outside any transaction (rule 8).
  defp propose_all(d, %{job: job}, pending, counts, known) do
    mode = questions_mode(d.config[:questions_inline], job)

    # The links are asked for next to the phrasings, never before them, and never fail the
    # import (IN14, IN18).
    links_call = Task.async(fn -> ask_links(d, job, pending) end)
    phrasings = phrasings(d, job, pending, mode)

    %{within: links, existing: existing, dropped: dropped, failed: failed} =
      await_links(links_call)

    suggested = length(links) + (existing |> Map.values() |> Enum.map(&length/1) |> Enum.sum())
    gaps = suggested_gaps(d, job, phrasings)

    counts =
      counts
      |> Map.put(:questions_mode, mode)
      |> Map.update(:phrasings, generated(phrasings), &(&1 + generated(phrasings)))
      |> Map.update(:links_suggested, suggested, &(&1 + suggested))
      |> Map.update(:links_dropped, dropped, &(&1 + dropped))
      |> links_failure(failed)

    {counts, known} =
      pending
      |> Enum.with_index()
      |> Enum.reduce({counts, known}, fn {p, k}, {counts, known} ->
        p = Map.put(p, :suggested, Map.get(existing, ref(p), []))
        proposed(d, job, p, {Enum.at(phrasings, k), Enum.at(gaps, k)}, counts, known)
      end)

    {counts, links, known}
  end

  # A field that carries the tail of the model's JSON is never proposed, whatever its origin: the
  # extractor cleans it (ExtractClaims) and this catches claims sent as `pre_extracted` too (ADR-050).
  defp reject_remnants({candidates, counts}) do
    {clean, dirty} = Enum.split_with(candidates, &no_remnant?/1)
    {clean, %{counts | dropped: counts.dropped + length(dirty)}}
  end

  defp no_remnant?(c) do
    fields = [c[:text], c[:excerpt], c[:area_reason]] ++ (c[:tags] || []) ++ (c[:questions] || [])
    not Enum.any?(fields, &ExtractClaims.remnant?/1)
  end

  # Each candidate is, in this order: one the segment had already proposed when it is run again, a
  # repetition of a proposal of this import (IN21), a duplicate of an active claim (IN2), or a proposal.
  # A repetition keeps how many times its excerpt had already been taken for the same claim, so that
  # each is cited at its own place.
  defp reconcile(d, segment, candidates, vectors, known, counts) do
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

  defp replays?(known, index), do: stored(known, index) != %{}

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

    %{acc | pending: acc.pending ++ [entry], seen: took(acc.seen, ref(entry), c)}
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
                known: Repeats.add(acc.known, ref(entry), target, c.text, vector),
                seen: took(acc.seen, ref(entry), c)
            }

          # another text than the one stored under its number
          {:new, _entry} ->
            update_in(acc.counts.dropped, &(&1 + 1))
        end

      into ->
        nth = Map.get(acc.seen, {into, normalize(c.excerpt)}, 0)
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
    do: Map.update(seen, {ref, normalize(excerpt)}, 1, &(&1 + 1))

  defp took(seen, _ref, _c), do: seen

  defp proposed(d, job, p, {questions, gap}, counts, known) do
    {status, claim_id} = propose(d, job, p, questions, gap, counts)

    known =
      if status == :queued and claim_id,
        do: Repeats.proposed(known, ref(p), claim_id),
        else: Repeats.dropped(known, ref(p))

    {count(counts, status, p.reconciliation), known}
  end

  # The repetitions add their citation once what they repeat is proposed. When that was refused, or
  # decided meanwhile so that it no longer says it, the repetition goes to another proposal that does,
  # or is proposed as any other, and the next ones may join that.
  defp join(d, segment, joins, acc) do
    Enum.reduce(joins, acc, fn repeat, {counts, links, known} ->
      case cite(d, segment, repeat, known) do
        {:joined, known} -> {Map.update(counts, :joined, 1, &(&1 + 1)), links, known}
        {:none, known} -> alone(d, segment, repeat, {counts, links, known})
      end
    end)
  end

  defp cite(d, %{job: job, index: index} = segment, repeat, known) do
    %{c: c, vector: vector} = repeat
    target = c[:area] || job.area

    into =
      if is_binary(known.ids[repeat.into]),
        do: repeat.into,
        else: Repeats.match(d, job, known, target, c.text, vector)

    case into && known.ids[into] do
      claim_id when is_binary(claim_id) ->
        if cite_standing(d, job, index, repeat, claim_id, target, known.texts[into]),
          do: {:joined, known},
          else: cite(d, segment, repeat, Repeats.dropped(known, into))

      _ ->
        {:none, known}
    end
  end

  # Whether it still stands is read in the transaction that writes the citation: the model calls of the
  # segment take long enough for it to be decided after it was matched.
  defp cite_standing(d, job, index, %{c: c, nth: nth}, claim_id, target, text) do
    {found, excerpt} = evidence(d, job, index, c, claim_id, {:repetition, nth})

    d.uow.in_areas(d.scope, Enum.uniq([job.area, target]), fn tx ->
      stands = Repeats.stands?(d, tx, job, claim_id, target, text)
      if stands, do: link(d, tx, claim_id, found, excerpt)
      stands
    end)
  end

  # A repetition whose number is that of a stored claim is proposed under one of its own.
  @apart 10_000

  defp alone(d, segment, %{n: n, c: c, vector: vector, taken: taken}, {counts, links, known}) do
    n = if taken, do: n + @apart, else: n

    case classify(d, segment, n, c, vector, counts) do
      {:duplicate, counts} ->
        {counts, links, known}

      {:new, entry} ->
        known = Repeats.add(known, ref(entry), entry.target, c.text, vector)
        {counts, more, known} = propose_all(d, segment, [entry], counts, known)
        {counts, links ++ more, known}
    end
  end

  defp classify(d, segment, n, c, vector, counts) do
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

  # A one-segment document asks for the phrasings in the extraction call itself: the model
  # has the whole document in front of it (ADR-039). Anything longer, or a pre-extracted
  # import, gets one batched call after classification, so only survivors are paid for.
  # A pre-extracted import may run with no model at all (ADR-015): the sweep adds the
  # phrasings later if the claim is published (ADR-039).
  defp questions_mode(_config, %{mode: :pre_extracted}), do: "none"

  defp questions_mode(:always, _job), do: "inline"
  defp questions_mode(:never, _job), do: "batched"

  defp questions_mode(_auto, job) do
    if length(job.segments || []) <= 1, do: "inline", else: "batched"
  end

  defp phrasings(_d, _job, [], _mode), do: []

  defp phrasings(d, _job, pending, "inline") do
    Enum.map(pending, &Enum.take(&1.c[:questions] || [], d.config.claim_questions))
  end

  defp phrasings(d, _job, pending, "batched"), do: batched_phrasings(d, pending)
  defp phrasings(_d, _job, pending, _none), do: Enum.map(pending, fn _ -> [] end)

  defp batched_phrasings(d, pending) do
    asked =
      pending
      |> Enum.map(fn p -> %{id: "#{p.index}:#{p.n}", text: p.c.text} end)
      |> Enum.chunk_every(d.config.import_batch_size)
      |> Enum.flat_map(fn batch ->
        case AskLlm.ask(d, ClaimQuestions, %{claims: batch}) do
          nil -> Enum.map(batch, &{&1.id, []})
          answered -> Enum.map(batch, &{&1.id, Map.get(answered, &1.id, []) || []})
        end
      end)
      |> Map.new()

    Enum.map(pending, fn p ->
      asked |> Map.get("#{p.index}:#{p.n}", []) |> Enum.take(d.config.claim_questions)
    end)
  end

  # What the model suggests for the claims of one segment (L1), cut down to the few likely ones
  # (L5). With `suggest_links: :document` the targets are the segment's own claims; with
  # `:network` they also include the active claims the importer can see (L4). Returns
  # `%{within: [link], existing: %{ref => [link]}, dropped: n}`: links between claims of this
  # import wait in the job; links to claims already in the network travel as the proposal's
  # `pending_links`. Anything that goes wrong is no links at all (IN14), with `failed` saying why.
  @links_timeout :timer.seconds(60)
  @none %{within: [], existing: %{}, dropped: 0, failed: nil}
  @targets_per_claim 8
  @max_targets 40

  # A proposal that updates a claim is absorbed into it when approved, so a link to or from it
  # would never be created: it is neither suggested nor offered as a target.
  defp ask_links(d, job, pending),
    do: links_for(d, job, Enum.reject(pending, &(&1.reconciliation == :updates)))

  # A `pre_extracted` import brings its own links: no model, no switch (L10, IN17).
  defp links_for(_d, %{mode: :pre_extracted}, pending), do: client_links(pending)

  defp links_for(d, job, pending) do
    mode = d.config[:suggest_links]

    if mode in [:document, :network] do
      targets = if mode == :network, do: link_targets(d, job, pending), else: []

      if length(pending) >= 2 or targets != [],
        do: ask_model_for_links(d, pending, targets),
        else: @none
    else
      @none
    end
  rescue
    e -> %{@none | failed: Exception.message(e)}
  catch
    kind, reason -> %{@none | failed: inspect({kind, reason})}
  end

  defp client_links(pending) do
    by_position = Map.new(pending, &{&1.c[:idx], &1})

    Enum.reduce(pending, @none, fn p, acc ->
      Enum.reduce(p.c[:links] || [], acc, &client_link(&1, p, by_position, &2))
    end)
  end

  defp client_link(%{to: to} = l, p, by_position, acc) when is_integer(to) do
    case by_position[to] do
      nil ->
        %{acc | dropped: acc.dropped + 1}

      q ->
        link = %{from: ref(p), to: ref(q), type: link_type(l.type), reason: l[:reason]}
        %{acc | within: acc.within ++ [link]}
    end
  end

  defp client_link(%{to: to} = l, p, _by_position, acc) when is_binary(to) do
    link = %{to: to, type: link_type(l.type), reason: l[:reason]}
    update_in(acc.existing[ref(p)], &((&1 || []) ++ [link]))
  end

  defp link_type(type) when is_atom(type), do: type
  defp link_type(type) when is_binary(type), do: String.to_existing_atom(type)

  defp ask_model_for_links(d, pending, targets) do
    claims = Enum.map(pending, &%{id: ref(&1), text: &1.c.text})
    named = targets |> Enum.with_index() |> Enum.map(fn {t, i} -> {"t#{i}", t} end)
    offered = Enum.map(named, fn {id, t} -> %{id: id, text: t.text} end)

    case AskLlm.ask(d, SuggestLinks, %{claims: claims, targets: offered}) do
      by_claim when is_map(by_claim) ->
        keep_links(d, by_claim, Map.new(named, fn {id, t} -> {id, t.id} end))

      _ ->
        %{@none | failed: "the model gave no usable answer"}
    end
  end

  # Active claims of the areas the importer can see that mean something like what is proposed:
  # the nearest few of each claim, with nothing the importer cannot see (VI1).
  defp link_targets(d, job, pending) do
    actor = Context.resolve!(d, job.actor)

    areas =
      for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    pending
    |> Enum.flat_map(&nearest_visible(d, actor, areas, &1))
    |> Enum.uniq_by(& &1.id)
    |> Enum.take(@max_targets)
  end

  defp nearest_visible(_d, _actor, [], _p), do: []

  defp nearest_visible(d, actor, areas, p) do
    hits =
      d.vectors.nearest(d.scope, p.vector, @targets_per_claim, %{areas: areas, kinds: [:claim]})

    claims = d.claims.get_many(d.scope, Enum.map(hits, & &1.id)) |> Map.new(&{&1.id, &1})

    # Only what means something like the claim: the nearest few of an unrelated network are noise.
    for hit <- hits,
        hit.score >= d.config.weak_threshold,
        c = claims[hit.id],
        c.kind == :claim and c.state == :active and Context.can_see?(d, actor, c),
        do: %{id: c.id, text: c.text}
  end

  defp keep_links(d, by_claim, targets) do
    threshold = d.config.link_threshold
    max = d.config.max_links_per_claim

    Enum.reduce(by_claim, @none, fn {from, found}, acc ->
      likely = Enum.filter(found, &(&1.confidence >= threshold))

      top = Enum.take(likely, max)
      acc = %{acc | dropped: acc.dropped + length(found) - length(top)}
      Enum.reduce(top, acc, &place(&1, from, targets, &2))
    end)
  end

  defp place(%{to: to} = link, from, targets, acc) do
    case targets[to] do
      nil -> %{acc | within: acc.within ++ [Map.put(link, :from, from)]}
      id -> update_in(acc.existing[from], &((&1 || []) ++ [%{link | to: id}]))
    end
  end

  defp await_links(task) do
    case Task.yield(task, @links_timeout) || Task.shutdown(task) do
      {:ok, result} -> result
      _ -> %{@none | failed: "the call did not answer in time"}
    end
  end

  # The links the caller named by hand (`link_to`) and the ones suggested for a claim of the network.
  defp pending_links(job, p) do
    case List.wrap(job.link_to) ++ (p[:suggested] || []) do
      [] -> nil
      links -> links
    end
  end

  # A failed or late call leaves the segment with no links and says so in the job (IN14); the
  # application layer has no logger, so the job is where the reason is kept.
  defp links_failure(counts, nil), do: counts

  defp links_failure(counts, reason),
    do: counts |> Map.update(:links_failed, 1, &(&1 + 1)) |> Map.put(:links_error, reason)

  defp ref(%{index: index, n: n}), do: "#{index}:#{n}"

  defp generated(phrasings), do: phrasings |> Enum.map(&length/1) |> Enum.sum()

  # The phrasings also meet the gaps the use predicted (ADR-039): a document that answers a
  # recorded question proposes closing it. Best effort: without embeddings, no suggestion.
  defp suggested_gaps(_d, _job, []), do: []

  # Only a gap the importer may meet: a hidden one would travel in the proposal, which is then
  # refused naming it (ADR-071).
  defp suggested_gaps(d, job, phrasings) do
    if d.config[:gap_crosscheck] do
      match_gaps(d, Context.resolve!(d, job.actor), phrasings)
    else
      Enum.map(phrasings, fn _ -> nil end)
    end
  end

  defp match_gaps(d, actor, phrasings) do
    entries = for {qs, i} <- Enum.with_index(phrasings), q <- qs, do: {i, q}

    if entries == [],
      do: none(phrasings),
      else: entries |> match(d, actor) |> by_phrase(phrasings)
  rescue
    # A missing model or a failing embedder never fails the import: it only loses the hint.
    _ -> none(phrasings)
  end

  defp none(phrasings), do: Enum.map(phrasings, fn _ -> nil end)

  defp match(entries, d, actor) do
    vectors = Context.embed!(d, Enum.map(entries, &elem(&1, 1)), :query)

    entries
    |> Enum.zip(vectors)
    |> Enum.reduce(%{}, fn entry, acc -> one_match(d, actor, entry, acc) end)
  end

  defp one_match(d, actor, {{i, q}, vector}, acc) do
    if Map.has_key?(acc, i),
      do: acc,
      else: put_match(acc, i, q, vector, SimilarGaps.find_similar_gap(d, q, vector, actor))
  end

  defp put_match(acc, _i, _q, _vector, nil), do: acc
  defp put_match(acc, i, _q, _vector, gap), do: Map.put(acc, i, gap.id)

  defp by_phrase(found, phrasings),
    do: Enum.with_index(phrasings, fn _qs, i -> Map.get(found, i) end)

  defp propose(d, job, p, questions, gap, counts) do
    %{index: index, n: n, c: c, vector: vector, target: target, nearest: nearest} = p

    cmd =
      Context.compact(%{
        request_id: "#{job.id}:#{index}:#{n}",
        type: if(p.reconciliation == :updates, do: :change, else: :new),
        about: if(p.reconciliation == :updates, do: nearest.id),
        area: target,
        text: c.text,
        claim_type: c[:claim_type],
        tags: c[:tags],
        context: job.context,
        resolves_gap: gap,
        source: %{location: job.location, excerpt: c.excerpt, official: job.official}
      })

    opts = %{
      force_review: true,
      silent: true,
      origin: if(job.mode == :pre_extracted, do: :local, else: :ingest),
      vector: vector,
      vault_ref: job.vault_ref,
      document: job.document_id && {job.document_id, job.document_version},
      document_fingerprint: job.document_fingerprint,
      effective_date: job.effective_date,
      pending_links: pending_links(job, p),
      import:
        Context.compact(%{
          job: job.id,
          batch: div(counts.proposed, d.config.import_batch_size),
          ref: ref(p),
          risk: @risk[p.reconciliation],
          reconciliation: p.reconciliation,
          questions: if(questions in [nil, []], do: nil, else: questions),
          gap: gap
        })
    }

    case Propose.run(d, job.actor, cmd, opts) do
      {:ok, r} ->
        link_evidence(d, job, index, c, r, :proposal)
        {r.status, r[:claim_id]}

      {:error, e} ->
        raise e
    end
  end

  # The claim keeps the way back to the text it was taken from (EV5): the fragments its excerpt
  # covers, or for text and Markdown the one at the position of its segment, with the excerpt.
  # Without fragments (pre-extracted, or no evidence kept) it has none.
  defp link_evidence(d, job, index, c, %{claim_id: claim_id}, as) when is_binary(claim_id) do
    case evidence(d, job, index, c, claim_id, as) do
      {[], _excerpt} ->
        :ok

      {found, excerpt} ->
        d.uow.in_area(d.scope, job.area, &link(d, &1, claim_id, found, excerpt))
    end
  end

  defp link_evidence(_d, _job, _index, _c, _result, _as), do: :ok

  defp evidence(
         d,
         %{document_id: document_id, document_version: version} = job,
         index,
         c,
         claim_id,
         as
       )
       when is_binary(document_id) and is_integer(version) do
    {positions, excerpt} = evidence_of(d, job, index, c, claim_id, as)
    ids = Enum.map(positions, &"#{document_id}:v#{version}:#{&1}")
    {d.fragments.get_many(d.scope, ids) |> Enum.filter(&linkable?(job, &1)), excerpt}
  end

  defp evidence(_d, _job, _index, _c, _claim_id, _as), do: {[], nil}

  defp link(d, tx, claim_id, found, excerpt),
    do: Enum.each(found, &(:ok = d.fragments.link(tx, claim_id, &1.id, excerpt)))

  # A pre-extracted claim was not taken from a segment of this import: no excerpt is recorded, and it is
  # not linked to a fragment that has a page, which would cite a page it may not be on (EV5).
  defp linkable?(%{mode: :pre_extracted}, fragment), do: is_nil(fragment.page)
  defp linkable?(_job, _fragment), do: true

  defp evidence_of(_d, %{mode: :pre_extracted}, index, _c, _claim_id, _as), do: {[index], nil}

  # A segment that is run again may get another answer from the model while the proposal stays the
  # one of the first run: the excerpt that counts is the one the claim keeps.
  # A repetition keeps its own.
  defp evidence_of(d, job, index, c, claim_id, as) do
    {excerpts, nth} =
      case as do
        :proposal ->
          claim = d.claims.get(d.scope, claim_id)
          {[claim && claim.source[:excerpt], c.excerpt], 0}

        {:repetition, nth} ->
          {[c.excerpt], nth}
      end

    {excerpt, covered} =
      excerpts
      |> Enum.filter(&is_binary/1)
      |> Enum.find_value({nil, []}, fn excerpt ->
        case covered(job.segments, index, excerpt, nth) do
          [] -> nil
          found -> {excerpt, found}
        end
      end)

    before = Enum.take(job.segments, index)
    offset = before |> Enum.map(&length(IndexFragments.parts(&1))) |> Enum.sum()

    case Enum.at(job.segments, index) do
      %{parts: _} -> {Enum.map(covered, &(&1 + offset)), excerpt}
      _ -> {[offset], excerpt}
    end
  end

  # Each claim keeps its position in the call: the links it brings name others by it (L10).
  defp candidates(_d, %{mode: :pre_extracted} = job, _area, _index),
    do: {Enum.with_index(job.pre_extracted, &Map.put(&1, :idx, &2)), job.counts}

  defp candidates(d, job, area, index) do
    seg = Enum.at(job.segments, index)
    actor = Context.resolve!(d, job.actor)

    other_areas =
      for a <- d.areas.tree(d.scope, nil),
          # only where the importer may propose, so a claim is never sent where it would be refused
          a.id != job.area and Context.can_see_area?(d, actor, a.id) and
            Context.level?(d, actor, a.id, :propose),
          do: a.id

    guide = d.guides.similar(d.scope, job.area, String.slice(seg.text, 0, 1000), 5)

    input = %{
      area: job.area,
      other_areas: other_areas,
      context: job.context,
      title: seg[:title],
      text: seg.text,
      guide: guide,
      questions: questions_mode(d.config[:questions_inline], job) == "inline"
    }

    extracted =
      AskLlm.ask(d, ExtractClaims, Map.merge(input, neighbours(job.segments, index))) ||
        raise "The model could not extract segment #{index}"

    # Deterministic check: the excerpt must appear literally in the segment (or, with pages, start in
    # it and end in the next one).
    literal = Enum.filter(extracted, &(covered(job.segments, index, &1.excerpt) != []))
    counts = %{job.counts | dropped: job.counts.dropped + length(extracted) - length(literal)}
    verify_if_protected(d, area, literal, counts)
  end

  # What a segment of a document with pages is read with (EV11): the last title, the end of the
  # previous segment and the start of the next one. Nothing for text and Markdown.
  @context_chars 500

  defp neighbours(segments, index) do
    case Enum.at(segments, index) do
      %{parts: _} = seg ->
        previous = if index > 0, do: Enum.at(segments, index - 1)
        following = Enum.at(segments, index + 1)

        Context.compact(%{
          last_title: if(!seg[:title], do: last_title(Enum.take(segments, index))),
          before: previous && last_words(previous.text),
          after: following && first_words(following.text)
        })

      _ ->
        %{}
    end
  end

  defp last_title(segments), do: segments |> Enum.reverse() |> Enum.find_value(& &1[:title])

  defp first_words(text) do
    case String.split_at(text, @context_chars) do
      {all, ""} -> all
      {head, tail} -> head |> cut_at_word(tail) |> String.trim_trailing()
    end
  end

  # The end of a text, read backwards so that the same cut applies.
  defp last_words(text),
    do: text |> String.reverse() |> first_words() |> String.reverse()

  # The parts of segment `index` the excerpt covers, as positions counted from its first part
  # (beyond its last one they are parts of the next segment); none when it is not there. Text and
  # Markdown have one part and no next one. With pages the excerpt may run into the next segment, but
  # must start in this one: what is only before or only after belongs to its neighbours. The first
  # place counts; a repetition takes the `nth` one after it, when there is one.
  defp covered(segments, index, excerpt, nth \\ 0) do
    seg = Enum.at(segments, index)

    following =
      case {seg, Enum.at(segments, index + 1)} do
        {%{parts: _}, %{} = next} -> IndexFragments.parts(next)
        _ -> []
      end

    own = IndexFragments.parts(seg)
    texts = Enum.map(own ++ following, &normalize(&1.text))
    needle = normalize(excerpt)
    limit = own |> length() |> then(&Enum.take(texts, &1)) |> Enum.join(" ") |> byte_size()

    places =
      if needle == "",
        do: [],
        else:
          texts
          |> Enum.join(" ")
          |> :binary.matches(needle)
          |> Enum.filter(fn {start, _} -> start < limit end)

    case Enum.at(places, nth) || List.first(places) do
      {start, length} -> overlapping(texts, start, start + length)
      nil -> []
    end
  end

  defp overlapping(texts, from, to) do
    texts
    |> Enum.map_reduce(0, fn text, at ->
      {{at, at + byte_size(text)}, at + byte_size(text) + 1}
    end)
    |> elem(0)
    |> Enum.with_index()
    |> Enum.filter(fn {{first, last}, _} -> first < to and from < last end)
    |> Enum.map(&elem(&1, 1))
  end

  # Protected areas get a second opinion from the model; anything it does not confirm is dropped.
  defp verify_if_protected(d, area, items, counts) do
    to_verify = Enum.filter(items, &protected_target?(d, area, &1))

    if to_verify == [] do
      {items, counts}
    else
      verdicts =
        AskLlm.ask(d, VerifyClaims, %{
          items: Enum.map(to_verify, &%{text: &1.text, excerpt: &1.excerpt})
        }) || raise "The model could not verify the extracted claims"

      rejected = for {c, false} <- Enum.zip(to_verify, verdicts), do: c
      {items -- rejected, %{counts | dropped: counts.dropped + length(rejected)}}
    end
  end

  defp protected_target?(d, area, c) do
    level = if c[:area], do: Context.must_area(d, c.area).policy.level, else: area.policy.level
    level == :protected
  end

  defp count(counts, :queued, reconciliation) do
    counts = %{counts | proposed: counts.proposed + 1}

    case reconciliation do
      :updates -> %{counts | updates: counts.updates + 1}
      :deviated -> %{counts | deviated: counts.deviated + 1}
      :new -> counts
    end
  end

  defp count(counts, _status, _reconciliation), do: %{counts | dropped: counts.dropped + 1}

  # Active claims of the area that the importer can see, most similar first.
  defp similar_active(d, actor, area, vector) do
    hits = d.vectors.nearest(d.scope, vector, 5, %{areas: [area], kinds: [:claim]})
    claims = d.claims.get_many(d.scope, Enum.map(hits, & &1.id)) |> Map.new(&{&1.id, &1})

    for hit <- hits,
        c = claims[hit.id],
        c && c.kind == :claim && c.state == :active && Context.can_see?(d, actor, c),
        do: %{id: hit.id, score: hit.score, text: c.text}
  end

  defp complete(d, job) do
    ctx = Context.new(d, Context.resolve!(d, job.actor))
    done = %{job | status: :done, finished_at: Context.now(d), error: nil}

    areas =
      d.claims.list(d.scope, %{states: [:proposed]})
      |> Enum.filter(&(&1.import && &1.import.job == job.id))
      |> Enum.map(& &1.area)
      |> then(&Enum.uniq([job.area | &1]))

    d.uow.in_areas(d.scope, areas, fn tx ->
      :ok = d.imports.save(tx, done)

      ev =
        Context.emit(ctx, tx, "ImportCompleted", "import:#{job.id}", job.area, %{
          counts: Map.delete(job.counts, :joined)
        })

      k = job.counts

      summary =
        "Import of #{job.location}: #{k.proposed} proposal(s) to review (#{k.updates} update(s), " <>
          "#{k.deviated} moved to another area), #{k.duplicates} duplicate(s) skipped, #{k.dropped} dropped." <>
          empty_pages(k)

      # first, so that a sender who also owns an area gets the whole of it
      Context.notify(ctx, tx, job.actor, ev, summary <> joined(d, ctx.actor, job))
      for a <- areas, do: Context.notify(ctx, tx, Context.must_area(d, a).owner, ev, summary)
    end)

    done
  end

  # An owner may not be able to read the document: how often it repeats itself is not theirs to know.
  defp joined(d, actor, %{counts: %{joined: n}} = job) do
    if is_nil(job.document_id) or Source.readable?(d, actor, job.document_id),
      do: " #{n} repetition(s) joined to an earlier proposal of this document.",
      else: ""
  end

  defp joined(_d, _actor, _job), do: ""

  defp empty_pages(%{pages_without_text: pages}),
    do: " Pages without text, not read: #{Enum.join(pages, ", ")}."

  defp empty_pages(_counts), do: ""

  defp normalize(s), do: s |> String.downcase() |> String.replace(~r/\s+/u, " ") |> String.trim()
end

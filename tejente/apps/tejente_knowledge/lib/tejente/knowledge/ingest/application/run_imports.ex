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

  While the AI of the network is stopped (AIK11) the job waits: it is run again, spends no attempt, keeps the
  last segment it saved and says why, in `error` and in `counts.failure.code`.

  Safe to re-run: a job resumes from its last saved segment, and proposals use
  deterministic request ids. Returns `{:ok, %{finished, failed, pending}}`.
  """
  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Documents.Application.Source

  alias Tejente.Knowledge.Ingest.Application.{
    Evidence,
    Extract,
    ImportLinks,
    LoadImport,
    Phrasings,
    Reconcile,
    Repeats
  }

  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{AiStopped, DomainError}

  @risk %{deviated: 3, updates: 2, new: 1}

  @spec run(Deps.t(), map()) ::
          {:ok, %{finished: [String.t()], failed: [String.t()], pending: [String.t()]}}
  def run(%Deps{} = d, _opts \\ %{}) do
    jobs = d.imports.runnable(d.scope)

    # an actor or an area newer than a shared configuration would spend an attempt of the job (PF13)
    d = if jobs == [], do: d, else: Deps.current(d)

    result =
      Enum.reduce(jobs, %{finished: [], failed: [], pending: []}, fn job, acc ->
        case run_job(d, job) do
          {:finished, id} -> %{acc | finished: acc.finished ++ [id]}
          {:failed, id} -> %{acc | failed: acc.failed ++ [id]}
          {:pending, id} -> %{acc | pending: acc.pending ++ [id]}
        end
      end)

    {:ok, result}
  end

  defp run_job(d, queued) do
    waited = waiting?(queued)
    queued = if waited, do: resume(queued), else: queued

    with {:ok, job} <- attempt(queued, fn -> LoadImport.load(d, queued, waited: waited) end),
         d = with_caller(d, job),
         {:ok, known} <- attempt(job, fn -> repeats(d, job, segment_count(job)) end),
         {:ok, job} <- process_segments(d, job, segment_count(job), known),
         {:ok, done} <- attempt(job, fn -> complete(d, job) end) do
      {:finished, done.id}
    else
      {:error, job, error} -> fail(d, job, error)
    end
  end

  defp waiting?(%{counts: %{failure: %{code: code}}}), do: AiStopped.code?(code)
  defp waiting?(_job), do: false

  # What a job waited for is said again only if it is still so.
  defp resume(job), do: %{job | error: nil, counts: Map.delete(job.counts, :failure)}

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
    if stopped?(error), do: wait(d, job, error), else: spend_attempt(d, job, error)
  end

  defp stopped?(%DomainError{code: code}), do: AiStopped.code?(code)
  defp stopped?(_error), do: false

  # AIK11: its status is the one it had, so it stays among those to run.
  defp wait(d, job, %DomainError{code: code, message: message}) do
    LoadImport.save_job(d, %{
      job
      | error: message,
        counts: Map.put(job.counts, :failure, %{code: code})
    })

    {:pending, job.id}
  end

  defp spend_attempt(d, job, error) do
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
      else: LoadImport.save_job(d, job)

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

        LoadImport.save_job(d, job)
        process_segments(d, job, segments, known)

      error ->
        error
    end
  end

  defp process_segment(d, job, index, known) do
    area = Context.must_area(d, job.area)

    {candidates, counts} =
      d |> Extract.candidates(job, area, index) |> Extract.reject_remnants()

    if candidates == [] and not Reconcile.replays?(known, index) do
      {counts, [], known}
    else
      vectors =
        if candidates == [],
          do: [],
          else: Context.embed!(d, Enum.map(candidates, & &1.text), :document)

      actor = Context.resolve!(d, job.actor)

      # Classify first: the phrasings are generated only for what becomes a proposal (ADR-039).
      segment = %{actor: actor, job: job, index: index}

      {pending, joins, counts, known} =
        Reconcile.reconcile(d, segment, candidates, vectors, known, counts)

      {counts, links, known} = propose_all(d, segment, pending, counts, known)
      {counts, links, known} = join(d, segment, joins, {counts, links, known})
      {counts, links, known}
    end
  end

  # What becomes a proposal gets its phrasings, its links and its predicted gap. The model calls run
  # outside any transaction (rule 8).
  defp propose_all(d, %{job: job}, pending, counts, known) do
    mode = Phrasings.questions_mode(d.config[:questions_inline], job)

    # The links are asked for next to the phrasings, never before them, and never fail the
    # import (IN14, IN18).
    links_call = Task.async(fn -> ImportLinks.ask_links(d, job, pending) end)

    phrasings =
      phrasings_or_stop(links_call, fn -> Phrasings.phrasings(d, job, pending, mode) end)

    %{within: links, existing: existing, dropped: dropped, failed: failed} =
      ImportLinks.await_links(links_call)

    suggested = length(links) + (existing |> Map.values() |> Enum.map(&length/1) |> Enum.sum())
    gaps = Phrasings.suggested_gaps(d, job, phrasings)

    counts =
      counts
      |> Map.put(:questions_mode, mode)
      |> Map.update(
        :phrasings,
        Phrasings.generated(phrasings),
        &(&1 + Phrasings.generated(phrasings))
      )
      |> Map.update(:links_suggested, suggested, &(&1 + suggested))
      |> Map.update(:links_dropped, dropped, &(&1 + dropped))
      |> links_failure(failed)

    {counts, known} =
      pending
      |> Enum.with_index()
      |> Enum.reduce({counts, known}, fn {p, k}, {counts, known} ->
        p = Map.put(p, :suggested, Map.get(existing, Repeats.ref(p), []))
        proposed(d, job, p, {Enum.at(phrasings, k), Enum.at(gaps, k)}, counts, known)
      end)

    {counts, links, known}
  end

  # A segment that fails leaves no links task behind: its answer would stay in the mailbox of the runner. It is
  # waited for, not killed: a call already sent is paid, so it has to be metered (AIK8).
  defp phrasings_or_stop(links_call, fun) do
    fun.()
  rescue
    e ->
      ImportLinks.await_links(links_call)
      reraise e, __STACKTRACE__
  end

  defp proposed(d, job, p, {questions, gap}, counts, known) do
    {status, claim_id} = propose(d, job, p, questions, gap, counts)

    known =
      if status == :queued and claim_id,
        do: Repeats.proposed(known, Repeats.ref(p), claim_id),
        else: Repeats.dropped(known, Repeats.ref(p))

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
        if Evidence.cite_standing(d, job, index, repeat, claim_id, target, known.texts[into]),
          do: {:joined, known},
          else: cite(d, segment, repeat, Repeats.dropped(known, into))

      _ ->
        {:none, known}
    end
  end

  # A repetition whose number is that of a stored claim is proposed under one of its own.
  @apart 10_000

  defp alone(d, segment, %{n: n, c: c, vector: vector, taken: taken}, {counts, links, known}) do
    n = if taken, do: n + @apart, else: n

    case Reconcile.classify(d, segment, n, c, vector, counts) do
      {:duplicate, counts} ->
        {counts, links, known}

      {:new, entry} ->
        known = Repeats.add(known, Repeats.ref(entry), entry.target, c.text, vector)
        {counts, more, known} = propose_all(d, segment, [entry], counts, known)
        {counts, links ++ more, known}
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
          ref: Repeats.ref(p),
          risk: @risk[p.reconciliation],
          reconciliation: p.reconciliation,
          questions: if(questions in [nil, []], do: nil, else: questions),
          gap: gap
        })
    }

    case Propose.run(d, job.actor, cmd, opts) do
      {:ok, r} ->
        Evidence.link_evidence(d, job, index, c, r, :proposal)
        {r.status, r[:claim_id]}

      {:error, e} ->
        raise e
    end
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
end

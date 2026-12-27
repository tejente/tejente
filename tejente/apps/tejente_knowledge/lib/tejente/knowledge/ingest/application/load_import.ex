defmodule Tejente.Knowledge.Ingest.Application.LoadImport do
  @moduledoc """
  The first run of an import: reads and segments its document, keeps its text as evidence and flags the claims
  that came from an older version of it.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Documents.Application.IndexFragments
  alias Tejente.Knowledge.Ingest.Application.Segments
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, ReadingError}
  alias Tejente.Knowledge.Shared.Domain.{SuspicionCause, TargetKind}

  def save_job(d, job), do: d.uow.in_area(d.scope, job.area, &d.imports.save(&1, job))

  # First run: read and segment the document, and flag claims from an older version of it. A run of a job that
  # was waiting for the AI (`waited: true`) does not flag them again: the run that was stopped already did, and
  # a claim its owner has renewed meanwhile stays renewed (AIK11).
  def load(d, job, opts \\ [])
  def load(_d, %{mode: :pre_extracted} = job, _opts), do: job
  def load(_d, %{segments: segments} = job, _opts) when is_list(segments), do: job

  def load(d, job, opts) do
    {content, media_type} = content_of(d, job)

    {sections, info} = read_sections(d, content, media_type)

    loaded = %{
      job
      | status: :running,
        counts: note_empty_pages(job.counts, info),
        media_type: media_type,
        document_fingerprint: job.document_fingerprint || TargetKind.fingerprint(content),
        segments: Segments.segment(sections, d.config.segment_chars)
    }

    unless opts[:waited], do: flag_changed_source(d, loaded)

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
end

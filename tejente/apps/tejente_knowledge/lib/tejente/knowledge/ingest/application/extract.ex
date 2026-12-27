defmodule Tejente.Knowledge.Ingest.Application.Extract do
  @moduledoc """
  The candidates of a segment: what the model extracts from it, or what a `pre_extracted` import brings, without
  the excerpts that are not literally there, what the check of a protected area does not confirm and the
  remnants of the model's JSON.
  """
  alias Tejente.Knowledge.Ingest.Application.{Excerpts, Phrasings}
  alias Tejente.Knowledge.Shared.Application.{AskLlm, Context}
  alias Tejente.Knowledge.Shared.Application.Prompts.{ExtractClaims, VerifyClaims}

  # A field that carries the tail of the model's JSON is never proposed, whatever its origin: the
  # extractor cleans it (ExtractClaims) and this catches claims sent as `pre_extracted` too (ADR-050).
  def reject_remnants({candidates, counts}) do
    {clean, dirty} = Enum.split_with(candidates, &no_remnant?/1)
    {clean, %{counts | dropped: counts.dropped + length(dirty)}}
  end

  defp no_remnant?(c) do
    fields = [c[:text], c[:excerpt], c[:area_reason]] ++ (c[:tags] || []) ++ (c[:questions] || [])
    not Enum.any?(fields, &ExtractClaims.remnant?/1)
  end

  # Each claim keeps its position in the call: the links it brings name others by it (L10).
  def candidates(_d, %{mode: :pre_extracted} = job, _area, _index),
    do: {Enum.with_index(job.pre_extracted, &Map.put(&1, :idx, &2)), job.counts}

  def candidates(d, job, area, index) do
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
      questions: Phrasings.questions_mode(d.config[:questions_inline], job) == "inline"
    }

    extracted =
      AskLlm.ask(d, ExtractClaims, Map.merge(input, Excerpts.neighbours(job.segments, index))) ||
        raise "The model could not extract segment #{index}"

    # Deterministic check: the excerpt must appear literally in the segment (or, with pages, start in
    # it and end in the next one).
    literal = Enum.filter(extracted, &(Excerpts.covered(job.segments, index, &1.excerpt) != []))
    counts = %{job.counts | dropped: job.counts.dropped + length(extracted) - length(literal)}
    verify_if_protected(d, area, literal, counts)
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
end

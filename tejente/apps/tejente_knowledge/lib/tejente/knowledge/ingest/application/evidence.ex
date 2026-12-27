defmodule Tejente.Knowledge.Ingest.Application.Evidence do
  @moduledoc """
  The way from a claim back to the fragments of the document its excerpt covers (EV5).
  """
  alias Tejente.Knowledge.Documents.Application.IndexFragments
  alias Tejente.Knowledge.Ingest.Application.{Excerpts, Repeats}

  # Whether it still stands is read in the transaction that writes the citation: the model calls of the
  # segment take long enough for it to be decided after it was matched.
  def cite_standing(d, job, index, %{c: c, nth: nth}, claim_id, target, text) do
    {found, excerpt} = evidence(d, job, index, c, claim_id, {:repetition, nth})

    d.uow.in_areas(d.scope, Enum.uniq([job.area, target]), fn tx ->
      stands = Repeats.stands?(d, tx, job, claim_id, target, text)
      if stands, do: link(d, tx, claim_id, found, excerpt)
      stands
    end)
  end

  # The claim keeps the way back to the text it was taken from (EV5): the fragments its excerpt
  # covers, or for text and Markdown the one at the position of its segment, with the excerpt.
  # Without fragments (pre-extracted, or no evidence kept) it has none.
  def link_evidence(d, job, index, c, %{claim_id: claim_id}, as) when is_binary(claim_id) do
    case evidence(d, job, index, c, claim_id, as) do
      {[], _excerpt} ->
        :ok

      {found, excerpt} ->
        d.uow.in_area(d.scope, job.area, &link(d, &1, claim_id, found, excerpt))
    end
  end

  def link_evidence(_d, _job, _index, _c, _result, _as), do: :ok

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
        case Excerpts.covered(job.segments, index, excerpt, nth) do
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
end

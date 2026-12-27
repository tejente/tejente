defmodule Tejente.Knowledge.Ingest.Application.Phrasings do
  @moduledoc """
  The questions each proposal of a segment answers, and the recorded gap they meet (ADR-039).
  """
  alias Tejente.Knowledge.Shared.Application.{AskLlm, Context, SimilarGaps}
  alias Tejente.Knowledge.Shared.Application.Prompts.ClaimQuestions

  # A one-segment document asks for the phrasings in the extraction call itself: the model
  # has the whole document in front of it (ADR-039). Anything longer, or a pre-extracted
  # import, gets one batched call after classification, so only survivors are paid for.
  # A pre-extracted import may run with no model at all (ADR-015): the sweep adds the
  # phrasings later if the claim is published (ADR-039).
  def questions_mode(_config, %{mode: :pre_extracted}), do: "none"

  def questions_mode(:always, _job), do: "inline"
  def questions_mode(:never, _job), do: "batched"

  def questions_mode(_auto, job) do
    if length(job.segments || []) <= 1, do: "inline", else: "batched"
  end

  def phrasings(_d, _job, [], _mode), do: []

  def phrasings(d, _job, pending, "inline") do
    Enum.map(pending, &Enum.take(&1.c[:questions] || [], d.config.claim_questions))
  end

  def phrasings(d, _job, pending, "batched"), do: batched_phrasings(d, pending)
  def phrasings(_d, _job, pending, _none), do: Enum.map(pending, fn _ -> [] end)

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

  def generated(phrasings), do: phrasings |> Enum.map(&length/1) |> Enum.sum()

  # The phrasings also meet the gaps the use predicted (ADR-039): a document that answers a
  # recorded question proposes closing it. Best effort: without embeddings, no suggestion.
  def suggested_gaps(_d, _job, []), do: []

  # Only a gap the importer may meet: a hidden one would travel in the proposal, which is then
  # refused naming it (ADR-071).
  def suggested_gaps(d, job, phrasings) do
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
end

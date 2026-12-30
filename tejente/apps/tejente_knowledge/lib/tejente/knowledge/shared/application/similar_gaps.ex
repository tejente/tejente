defmodule Tejente.Knowledge.Shared.Application.SimilarGaps do
  @moduledoc """
  Finding the gap a question belongs to,
  shared by `report_gap`, `explore` and `ingest`: similar in meaning above
  `gap_similarity` and asking the same thing in words (ADR-029), or in another
  language when the vectors agree (ADR-036).

  A gap closed as `duplicate` is the memory of a question the owner already
  answered elsewhere: it stops the question being predicted again and makes
  `report_gap` reopen its canonical gap.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.SameQuestion

  @unassigned "_unassigned"
  @matchable [:open, :proposed, :predicted]
  @canonical [:open, :proposed, :resolved, :closed]
  # how many of the closest gaps are looked at
  @near 10

  @doc "Lock name for gaps that have no area yet."
  def unassigned, do: @unassigned

  @doc "Gap states a repeated question may join."
  def matchable, do: @matchable

  @doc """
  An open, proposed or predicted gap asking the same question, or nil. With `actor`, only one they may
  meet: of an area they read, of no area, or of `named`, the area they asked for (a door, DS6). Any other
  is left out as if it did not exist, so that joining it never tells what an area holds (SPRINT-034).
  """
  def find_similar_gap(%Deps{} = d, question, vector, actor \\ nil, named \\ nil) do
    nearest_gaps(d, vector, {actor, named})
    |> Enum.find(&joins?(d, question, vector, &1))
  end

  defp joins?(d, question, vector, gap),
    do: gap.state in @matchable and same?(d, question, vector, gap)

  @doc "`find_similar_gap/4` of each `{question, vector}`, in their order, with two reads for all."
  def find_similar_gaps(%Deps{} = _d, [], _actor), do: []

  def find_similar_gaps(%Deps{} = d, asked, actor) do
    vectors = Enum.map(asked, &elem(&1, 1))

    near =
      d.scope
      |> d.vectors.nearest_each(vectors, @near, %{kinds: [:gap]})
      |> Enum.map(&close(d, &1))

    ids = near |> Enum.concat() |> Enum.uniq()
    gaps = d.scope |> d.gaps.get_many(ids) |> Map.new(&{&1.id, &1})

    Enum.zip_with(asked, near, fn {question, vector}, ids ->
      ids
      |> Enum.flat_map(&List.wrap(gaps[&1]))
      |> Enum.filter(&meets?(d, {actor, nil}, &1))
      |> Enum.find(&joins?(d, question, vector, &1))
    end)
  end

  @doc """
  The canonical gap of a question whose earlier gap was closed as `duplicate`
  (ADR-036): predicted gaps are not created again and `report_gap` reopens it.
  """
  def find_closed_duplicate(%Deps{} = d, question, vector, actor \\ nil, named \\ nil) do
    nearest_gaps(d, vector, {actor, named})
    |> Enum.find_value(fn gap ->
      if gap.state == :closed && gap.close_reason == :duplicate &&
           same?(d, question, vector, gap) do
        # Without a canonical gap it is its own: closing as duplicate always leaves memory.
        canonical_or_itself(d, {actor, named}, gap)
      end
    end)
  end

  defp canonical_or_itself(d, asker, gap) do
    canonical = gap.canonical_gap_id && d.gaps.get(d.scope, gap.canonical_gap_id)
    if canonical && meets?(d, asker, canonical), do: canonical, else: gap
  end

  @doc "The gap this one duplicates, among open, proposed, resolved and closed, or nil."
  def find_canonical(%Deps{} = d, gap, actor \\ nil) do
    if gap.vector, do: canonical_of(d, gap, actor)
  end

  defp canonical_of(d, gap, actor) do
    d |> nearest_gaps(gap.vector, {actor, nil}) |> Enum.find_value(&canonical?(d, gap, &1))
  end

  defp canonical?(d, gap, candidate) do
    cond do
      candidate.id == gap.id -> nil
      candidate.state not in @canonical -> nil
      not same?(d, gap.question, gap.vector, candidate) -> nil
      true -> candidate
    end
  end

  defp meets?(_d, {nil, _named}, _gap), do: true
  defp meets?(_d, _asker, %{area: nil}), do: true
  defp meets?(_d, {_actor, area}, %{area: area}), do: true
  defp meets?(d, {actor, _named}, gap), do: Context.can_see_area?(d, actor, gap.area)

  defp nearest_gaps(%Deps{} = d, vector, asker) do
    near = close(d, d.vectors.nearest(d.scope, vector, @near, %{kinds: [:gap]}))

    d.scope
    |> d.gaps.get_many(near)
    |> Enum.filter(&meets?(d, asker, &1))
  end

  defp close(d, hits),
    do: hits |> Enum.take_while(&(&1.score >= d.config.gap_similarity)) |> Enum.map(& &1.id)

  defp same?(d, question, vector, gap) do
    SameQuestion.same?(
      question,
      gap.question,
      {vector, gap.vector},
      d.config.same_question_similarity
    )
  end
end

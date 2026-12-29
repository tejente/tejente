defmodule Tejente.Knowledge.Shared.Application.PredictGap do
  @moduledoc """
  Records a question the network could not answer as a predicted gap (ADR-008, ADR-038), unless a
  similar gap already exists or the question was closed as a duplicate. Shared by `explore`
  (`likely_gaps`) and `search` (a question only a document's text answers, request 13).

  An item is `%{question, vector, area, reason}`; `save_one/3` returns it with the `gap_id` and
  `gap_kind` of the gap it joined or created, or `suppressed: true`.
  """
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Shared.Application.{Context, SimilarGaps}

  @doc """
  `save_one/4` of each item, in their order. What each joins is looked for at once: while nothing has to be
  written that is all that is read; from the first item that writes, one by one, as what it writes may be what
  the next one joins.
  """
  def save_all(d, ctx, items, opts \\ []) do
    found =
      SimilarGaps.find_similar_gaps(d, Enum.map(items, &{&1.question, &1.vector}), opts[:for])

    {settled, rest} = Enum.zip(items, found) |> Enum.split_while(&settled?/1)

    Enum.map(settled, fn {item, gap} -> joined(item, gap) end) ++
      Enum.map(rest, fn {item, _} -> save_one(d, ctx, item, opts) end)
  end

  # joining it writes nothing
  defp settled?({_item, nil}), do: false

  defp settled?({item, gap}),
    do: !item[:requester] and not (is_nil(gap.area) and !!item[:area])

  defp joined(item, existing),
    do:
      Map.merge(item, %{
        gap_id: existing.id,
        gap_kind: existing.kind,
        area: existing.area || item[:area]
      })

  # `opts[:for]` is the actor the item is answered to: they never meet a gap of an area that is not there
  # for them.
  def save_one(d, ctx, item, opts \\ []) do
    case SimilarGaps.find_similar_gap(d, item.question, item.vector, opts[:for]) do
      nil ->
        predict_or_suppress(d, ctx, item, opts[:for])

      # An area someone assigned by hand beats the one the searches suggest (ADR-038).
      existing ->
        area = existing.area || item[:area]
        item = joined(item, existing)

        cond do
          item[:requester] -> join(d, ctx, existing, area, item)
          is_nil(existing.area) and item[:area] -> assign_area(d, ctx, existing, item[:area])
          true -> :ok
        end

        item
    end
  end

  # Whoever asked is one more requester of the gap that already holds the question (GP2); a
  # gap left without an area takes the one the search suggests in the same step.
  defp join(d, ctx, gap, area, item) do
    d.uow.in_area(d.scope, gap.area || area || SimilarGaps.unassigned(), fn tx ->
      current = d.gaps.get(tx, gap.id)

      joined =
        current
        |> Gap.add_requester(ctx.actor.id, ctx.actor.roles)
        |> Map.update!(:area, &(&1 || area))
        |> Map.update!(:possible_evidence, &(&1 || item[:possible_evidence]))

      :ok = d.gaps.save(tx, joined)

      Context.emit(ctx, tx, "GapRepeated", "gap:#{joined.id}", joined.area, %{
        question: joined.question,
        count: joined.count
      })

      :ok
    end)
  end

  # A prediction that was left without an area takes the one its searches suggest, so the
  # owner sees it in `to_review` and `list_areas` counts it (ADR-038).
  defp assign_area(d, ctx, gap, area) do
    d.uow.in_area(d.scope, area, fn tx ->
      current = d.gaps.get(tx, gap.id)

      if is_nil(current.area) do
        :ok = d.gaps.save(tx, %{current | area: area})

        Context.emit(ctx, tx, "GapAssigned", "gap:#{current.id}", area, %{
          from: nil,
          to: area,
          actor: ctx.actor.id
        })
      end

      :ok
    end)
  end

  # A question closed as duplicate is not predicted again (ADR-036).
  defp predict_or_suppress(d, ctx, item, actor) do
    case SimilarGaps.find_closed_duplicate(d, item.question, item.vector, actor) do
      nil -> Map.merge(item, %{gap_id: predict(d, ctx, item), gap_kind: :predicted})
      _canonical -> Map.put(item, :suppressed, true)
    end
  end

  defp predict(d, ctx, item) do
    d.uow.in_area(d.scope, item[:area] || SimilarGaps.unassigned(), fn tx ->
      model = d.embedder.model(d.scope)

      gap = %Gap{
        id: Context.next_id(d, "gap"),
        question: item.question,
        vector: item.vector,
        vector_model: model,
        area: item[:area],
        kind: :predicted,
        state: :predicted,
        origin: item[:origin] || :searched,
        possible_evidence: item[:possible_evidence],
        requesters: [],
        count: 0
      }

      gap =
        if item[:requester], do: Gap.add_requester(gap, ctx.actor.id, ctx.actor.roles), else: gap

      :ok = d.vectors.upsert(tx, gap.id, gap.vector, %{kind: :gap, area: gap.area, model: model})
      :ok = d.gaps.save(tx, gap)

      Context.emit(ctx, tx, "GapPredicted", "gap:#{gap.id}", gap.area, %{
        question: gap.question,
        reason: item.reason
      })

      gap.id
    end)
  end
end

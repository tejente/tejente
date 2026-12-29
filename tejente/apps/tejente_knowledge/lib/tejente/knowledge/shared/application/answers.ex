defmodule Tejente.Knowledge.Shared.Application.Answers do
  @moduledoc """
  Whether the network answers a question today, by the same measure `search`
  uses.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @candidates 20
  @judged 3

  @doc "The closest active claim the actor can see that is similar enough to answer, or nil."
  def answering_claim(%Deps{} = d, actor, vector, areas \\ nil) do
    d
    |> nearest(vector, Context.readable_areas(d, actor, areas))
    |> Enum.take_while(&(&1.score >= d.config.answer_threshold))
    |> Enum.find_value(fn hit ->
      claim = d.claims.get(d.scope, hit.id)

      if claim && claim.kind == :claim && claim.state == :active &&
           Context.can_see?(d, actor, claim),
         do: claim
    end)
  end

  @doc """
  `answering_claim/4` of each of `vectors`, in their order, with a number of reads that does not grow with them.
  """
  def answering_claims(d, actor, vectors, areas \\ nil)
  def answering_claims(_d, _actor, [], _areas), do: []

  def answering_claims(%Deps{} = d, actor, vectors, areas) do
    hits =
      d
      |> nearest_each(vectors, Context.readable_areas(d, actor, areas))
      |> Enum.map(fn hits -> Enum.take_while(hits, &(&1.score >= d.config.answer_threshold)) end)

    ids = hits |> Enum.flat_map(fn list -> Enum.map(list, & &1.id) end) |> Enum.uniq()

    claims =
      for c <- d.claims.get_many(d.scope, ids),
          c.kind == :claim and c.state == :active and Context.can_see?(d, actor, c),
          into: %{},
          do: {c.id, c}

    Enum.map(hits, fn list -> Enum.find_value(list, &claims[&1.id]) end)
  end

  defp nearest_each(_d, vectors, []), do: Enum.map(vectors, fn _ -> [] end)

  defp nearest_each(d, vectors, areas),
    do: d.vectors.nearest_each(d.scope, vectors, @candidates, filter(areas))

  @doc """
  The first active claim the actor can see that the answer judge says answers `question`, with its
  verdict, or nil (GP7–GP10). Only the closest #{@judged} claims at or above `candidate_threshold`
  are judged. It fails closed: no judge, an error, a refusal or anything but a verdict is "no". But a judge that
  was not asked because the AI of the network is stopped raises why (AIK10): taking it as "no" would declare a
  gap for what may be answered.

  Returns `%{claim: claim, score: s, confidence: c, model: m}`.
  """
  def judged_claim(%Deps{} = d, actor, question, vector, areas \\ nil) do
    if d.judge do
      d
      |> candidates(actor, vector, areas)
      |> Enum.find_value(&accepted(d, question, &1))
    end
  end

  # A claim answers through its own wording or through a phrasing it was indexed with (ADR-039).
  defp nearest(_d, _vector, []), do: []

  defp nearest(d, vector, areas),
    do: d.vectors.nearest(d.scope, vector, @candidates, filter(areas))

  defp filter(nil), do: %{kinds: [:claim], origins: [:text, :alias]}
  defp filter(areas), do: %{kinds: [:claim], areas: areas, origins: [:text, :alias]}

  defp candidates(d, actor, vector, areas) do
    d
    |> nearest(vector, Context.readable_areas(d, actor, areas))
    |> Enum.take_while(&(&1.score >= d.config.candidate_threshold))
    |> Stream.map(&d.claims.get(d.scope, &1.id))
    |> Stream.filter(&(&1 && &1.kind == :claim && &1.state == :active))
    |> Stream.filter(&Context.can_see?(d, actor, &1))
    |> Enum.take(@judged)
  end

  defp accepted(d, question, claim) do
    case verdict(d, question, claim) do
      {:ok, %{answers?: true, score: score, confidence: confidence, model: model}}
      when is_number(score) and score >= d.config.judge_threshold ->
        %{claim: claim, score: score, confidence: confidence, model: model}

      _ ->
        nil
    end
  end

  # GP11: the kept verdict of (question, claim version, model), or a new judgement, which is kept.
  # Never inside a transaction: this runs before the unit of work (rule 8).
  defp verdict(d, question, claim) do
    model = model(d)
    hash = question_hash(question)

    case cached(d, hash, claim, model) do
      %{score: score, confidence: confidence} ->
        {:ok,
         %{
           answers?: score >= 0.5,
           score: score,
           confidence: confidence,
           model: model,
           cached?: true
         }}

      nil ->
        result = safe_judge(d, question, claim)
        stopped!(result)
        keep(d, hash, claim, model, result)
        result
    end
  end

  defp cached(%{verdicts: nil}, _hash, _claim, _model), do: nil

  defp cached(d, hash, claim, model) do
    d.verdicts.get(d.scope, hash, claim.id, claim.version, model)
  rescue
    _ -> nil
  end

  defp keep(%{verdicts: nil}, _hash, _claim, _model, _result), do: :ok

  defp keep(d, hash, claim, model, {:ok, %{score: score, confidence: confidence}})
       when is_number(score) and is_number(confidence) do
    d.verdicts.save(d.scope, hash, claim.id, claim.version, model, %{
      score: score,
      confidence: confidence
    })
  rescue
    _ -> :ok
  end

  defp keep(_d, _hash, _claim, _model, _result), do: :ok

  defp stopped!({:error, reason}), do: Context.ai_stopped!(reason)
  defp stopped!(_result), do: :ok

  # The model of the judge is part of the key; an adapter without `model/1` uses the configuration.
  defp model(d) do
    if Code.ensure_loaded?(d.judge) and function_exported?(d.judge, :model, 1),
      do: d.judge.model(d.scope),
      else: d.config.judge_model
  end

  defp question_hash(question) do
    normalized = question |> String.trim() |> String.replace(~r/\s+/u, " ")
    :sha256 |> :crypto.hash(normalized) |> Base.encode16(case: :lower)
  end

  defp safe_judge(d, question, claim) do
    d.judge.judge(d.scope, question, claim)
  rescue
    _ -> :error
  catch
    _, _ -> :error
  end
end

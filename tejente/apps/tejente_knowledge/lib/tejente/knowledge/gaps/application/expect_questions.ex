defmodule Tejente.Knowledge.Gaps.Application.ExpectQuestions do
  @moduledoc """
  expect_questions (request 16, GP4): the owner of an area declares the questions it should answer.
  Each one that no active claim answers and no gap holds yet is born as a predicted gap of the area,
  marked `origin: declared` and with nobody behind it: work the owner planned, ready for the people
  who can cover it. A declared gap never counts as a requester.

  `cmd`: `request_id`, `area` and `questions` (1–20). At most #{100} declared gaps may be open in an
  area: past that the call answers `limit_reached` and the owner covers or closes some first.

  Returns `{:ok, %{area, created: [%{gap_id, question}], skipped: [%{question, reason, ...}]}}`; a
  question is skipped when `answered` (GP7: a claim the answer judge accepted, with its `claim_id`, `score`,
  `confidence`, `judged_by` and `threshold`; being on the same topic is not enough), `already_a_gap` (with the `gap_id`),
  `closed_as_duplicate`, `repeated` in the same call or over the `area_limit`.
  """
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Shared.Application.{Answers, Context, Deps, PredictGap, SimilarGaps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @per_call 20
  @per_area 100

  def per_area, do: @per_area

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> expect(d, actor_id, cmd) end)

  defp expect(d, actor_id, cmd) do
    key = Context.idempotency_key("expect_questions", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> expect_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp expect_new(d, actor_id, cmd, key) do
    questions = clean(cmd[:questions])

    if questions == [] or length(questions) > @per_call,
      do: Context.fail!(:invalid_input, "questions is a list of 1 to #{@per_call} questions")

    area = cmd[:area] || Context.fail!(:invalid_input, "area is required")
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)

    if !Context.can_see_area?(d, actor, area),
      do: Context.fail!(:area_not_found, "Area #{area} not found")

    # Declaring what an area should answer is deciding on its gaps: the rule of close_gap.
    :ok = Context.authorize(d, actor, area, "close_gap")
    open = open_declared(d, area)

    if open >= @per_area,
      do:
        Context.fail!(
          :limit_reached,
          "Area #{area} already has #{open} declared questions open: at most #{@per_area}"
        )

    # the judge's cost is charged to the area it is declared for (GP12)
    d = with_area(d, area)
    vectors = Context.embed!(d, questions, :query)
    ctx = Context.new(d, actor)

    {created, skipped, _room} =
      questions
      |> Enum.zip(vectors)
      |> Enum.reduce({[], [], @per_area - open}, &declare(d, ctx, area, &1, &2))

    result = %{area: area, created: Enum.reverse(created), skipped: Enum.reverse(skipped)}
    :ok = d.idempotency.save(d.scope, key, result)
    result
  end

  defp with_area(d, area),
    do: %{d | scope: %{d.scope | caller: Map.put(d.scope.caller || %{}, :area, area)}}

  defp clean(nil), do: []

  defp clean(questions) do
    questions
    |> Enum.map(&(&1 |> to_string() |> String.trim() |> String.replace(~r/\s+/u, " ")))
    |> Enum.reject(&(&1 == ""))
  end

  defp open_declared(d, area) do
    d.gaps.list(d.scope, %{area: area, states: [:predicted, :open]})
    |> Enum.count(&(Gap.origin(&1) == :declared))
  end

  defp answered(d, question, verdict) do
    %{
      question: question,
      reason: :answered,
      claim_id: verdict.claim.id,
      score: verdict.score,
      confidence: verdict.confidence,
      judged_by: verdict.model,
      threshold: d.config.judge_threshold
    }
  end

  defp declare(d, ctx, area, {question, vector}, {created, skipped, room}) do
    cond do
      Enum.any?(created ++ skipped, &(&1.question == question)) ->
        {created, [%{question: question, reason: :repeated} | skipped], room}

      room <= 0 ->
        {created, [%{question: question, reason: :area_limit} | skipped], room}

      verdict = Answers.judged_claim(d, ctx.actor, question, vector) ->
        {created, [answered(d, question, verdict) | skipped], room}

      gap = SimilarGaps.find_similar_gap(d, question, vector, ctx.actor) ->
        {created, [%{question: question, reason: :already_a_gap, gap_id: gap.id} | skipped], room}

      true ->
        item = %{
          question: question,
          vector: vector,
          area: area,
          origin: :declared,
          reason: "declared by the owner of the area"
        }

        case PredictGap.save_one(d, ctx, item, for: ctx.actor) do
          %{suppressed: true} ->
            {created, [%{question: question, reason: :closed_as_duplicate} | skipped], room}

          %{gap_id: id} ->
            {[%{gap_id: id, question: question} | created], skipped, room - 1}
        end
    end
  end
end

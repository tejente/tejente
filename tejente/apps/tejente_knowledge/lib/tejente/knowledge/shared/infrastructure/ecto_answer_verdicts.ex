defmodule Tejente.Knowledge.Shared.Infrastructure.EctoAnswerVerdicts do
  @moduledoc "The verdicts of the answer judge (GP11), one row per question, claim version and model."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AnswerVerdicts

  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @impl true
  def get(scope, question_hash, claim, version, model) do
    case Sql.rows(
           """
           SELECT score, confidence FROM knowledge.answer_verdicts
           WHERE network_id = $1 AND question_hash = $2 AND claim = $3 AND version = $4 AND model = $5
           """,
           [Sql.network(scope), question_hash, claim, version, model]
         ) do
      [[score, confidence]] -> %{score: score, confidence: confidence}
      [] -> nil
    end
  end

  @impl true
  def save(scope, question_hash, claim, version, model, %{score: score, confidence: confidence}) do
    Sql.run(
      """
      INSERT INTO knowledge.answer_verdicts
        (network_id, question_hash, claim, version, model, score, confidence, judged_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, now())
      ON CONFLICT (network_id, question_hash, claim, version, model)
      DO UPDATE SET score = $6, confidence = $7, judged_at = now()
      """,
      [
        Sql.network(scope),
        question_hash,
        claim,
        version,
        model,
        score / 1,
        confidence / 1
      ]
    )

    :ok
  end
end

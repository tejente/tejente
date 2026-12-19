defmodule Tejente.Knowledge.Shared.Infrastructure.EctoQuestionCache do
  @moduledoc """
  The phrasings of a claim version (ADR-014/039). `question` keeps
  the first one for older readers; `questions` holds the list.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.QuestionCache

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(scope, claim_id, version) do
    case Sql.rows(
           """
           SELECT questions, question FROM knowledge.question_cache
           WHERE network_id = $1 AND claim = $2 AND version = $3
           """,
           [Sql.network(scope), claim_id, version]
         ) do
      [[questions, question]] -> questions(questions, question)
      [] -> nil
    end
  end

  @impl true
  def save(scope, claim_id, version, questions) do
    [first | _] = questions

    Sql.run(
      """
      INSERT INTO knowledge.question_cache (network_id, claim, version, question, questions)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, claim, version) DO UPDATE SET question = $4, questions = $5
      """,
      [Sql.network(scope), claim_id, version, first, Codec.encode(questions)]
    )

    :ok
  end

  defp questions(nil, nil), do: nil
  defp questions([], nil), do: nil
  defp questions(nil, question), do: [question]
  defp questions(list, _question) when is_list(list), do: list
end

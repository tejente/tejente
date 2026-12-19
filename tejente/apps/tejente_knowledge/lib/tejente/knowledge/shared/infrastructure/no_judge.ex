defmodule Tejente.Knowledge.Shared.Infrastructure.NoJudge do
  @moduledoc "No answer judge configured: nothing is ever judged to answer, so `expect_questions` never skips as `answered`."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AnswerJudge

  @impl true
  def judge(_scope, _question, _claim), do: {:error, :judge_unavailable}
end

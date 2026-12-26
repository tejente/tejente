defmodule TejenteWeb.Mcp.Definitions.ExpectQuestions do
  @moduledoc "The `expect_questions` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        area: id(),
        questions: list(text(500), 20) |> Map.put(:minItems, 1)
      },
      ["requestId", "area", "questions"]
    )
  end

  def description do
    "As an owner of an area: declare the questions it should answer (1 to 20 per call, at most 100 declared open per area). Each one that no active claim answers and no gap holds yet is born as a predicted gap of the area, marked origin `declared` and with nobody asking. A claim answers only when a judge says it does, not for being on the same topic: `answered` carries the claim_id, score, confidence, judged_by and threshold, and with no judge available every question is a gap. It answers which it created and which it skipped and why (answered, already a gap, closed as duplicate, repeated, area limit). Nothing is required: an area with no declared question works as before."
  end

  def help do
    one(
      schema(),
      "As an area owner, declare the questions the area should answer.",
      ~w(requestId area questions),
      [
        %{
          "requestId" => rid(),
          "area" => "general",
          "questions" => ["Who signs contracts?"]
        }
      ],
      rules: [
        "1 to 20 questions per call.",
        "A question is skipped as answered only when a judge says an active claim answers it (shows claim_id, score, confidence, judged_by, threshold); the same topic is not enough.",
        "With no judge available no question is answered: each one becomes a gap."
      ]
    )
  end
end

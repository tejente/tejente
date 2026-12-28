defmodule TejenteWeb.Mcp.Definitions.ReportGap do
  @moduledoc "The `report_gap` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        question: text(2000),
        suggestedArea: id(),
        context: %{type: "string", maxLength: 2000},
        mayKnow:
          Map.put(list(id(), 3), :description, "Members who may know the answer, by actorId.")
      },
      ["requestId", "question"]
    )
  end

  def description do
    "Record a question the network does not answer (a search with `outcome: none` or `weak`), " <>
      "so an area owner can cover it. This is how the network learns what to document next. " <>
      "`suggestedArea` may name an area of `doors` in the answer of a search: the area exists and you " <>
      "were told who owns it, so the gap goes to that owner and only the gap and the area come back. " <>
      "An area that is invisible to you is not found. Only who decides the gap reads `context` and " <>
      "`mayKnow`; nobody named is told."
  end

  def help do
    one(
      schema(),
      "Record a question the network cannot answer, with context.",
      ~w(requestId question),
      [%{"requestId" => rid(), "question" => "Who approves a discount?"}],
      rules: [
        "search already registers unanswered questions: this adds context.",
        "mayKnow takes up to 3 members (who_knows prepares it): who decides the gap reads it, nobody is told.",
        "suggestedArea may name an area of `doors` in the answer of a search: the gap goes to its owner and only the gap and the area come back. An area that is invisible to you is not found."
      ]
    )
  end
end

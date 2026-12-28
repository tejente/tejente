defmodule TejenteWeb.Mcp.Definitions.WhoKnows do
  @moduledoc "The `who_knows` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do: obj(%{question: text(2000), areas: ids()}, ["question"])

  def description do
    "Whom your user may ask about a topic or a question: who is responsible, who wrote about it and who " <>
      "owns the area. It prepares the handoff and, when the network has no answer, the gap; it sends and " <>
      "writes nothing."
  end

  def help do
    one(
      schema(),
      "Find whom to ask about something, and what to send them.",
      ["question"],
      [%{"question" => "Who signs a building permit appeal?"}],
      rules: [
        "people says who wrote about it or answers for it, not who knows most: it is not for judging anybody.",
        "Ask your user before sending anything: handoff is ready to pass to the tool handoff, gap.reportGap to report_gap.",
        "gap.settle says what to agree with your user before sending the gap; a bare topic gets no gap ready.",
        "Who imported, approved or moved a claim does not come out as its author. Only claims you can read count.",
        "It needs the permissions to read claims and members."
      ],
      see_also: ["search", "handoff", "report_gap", "member"]
    )
  end
end

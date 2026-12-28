defmodule TejenteWeb.Mcp.Definitions.Search do
  @moduledoc "The `search` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(
        %{
          question: text(2000),
          areas: ids(),
          scope: scope(),
          states: list(enum(~w(active suspect disputed expired historical)), 5),
          includeHistorical: bool(),
          limit: int(1, 50, %{description: "Default 10."})
        },
        ["question"]
      )

  def description do
    "Ask the network anything you do not know, even if you doubt it was written down. It " <>
      "answers with an owned claim or does not (`outcome: none`): then say it is not known, " <>
      "never present the results as the answer, and record the question with report_gap if it " <>
      "matters. Pass on every `notice`. A result of type `pointer` is live data: follow its " <>
      "`instruction` and never answer with its text. A result with `pointers` is the criterion; each pointer says where the live data is (`instruction`, `use_note`): follow it. When no claim answers it may add `evidence`: " <>
      "literal text of documents, labelled `unapproved`, with its document, version and position (and `page` when the document has pages). It is " <>
      "not an answer: quote it as the text of that document, never as what the company affirms. A question the network cannot answer at all is registered as a gap for the area's owner by itself; report_gap only adds context. " <>
      "When the question names an entity you can read (by name, alias or external id) it adds `entities` apart from `results`, with a summary of what hangs on each: read the card with the entity tool, action get. It is not an answer and does not change `outcome`. " <>
      "When nothing you can read answers, it may add `doors`: an area you cannot read that has knowledge about the question, with its owner and no content. Never guess what a door hides: say that it exists and who owns it, and follow `guidance` to leave a gap for that owner with report_gap (suggestedArea) or to ask for access with the access tool (action request)."
  end

  def help do
    one(
      schema(),
      "Ask anything you do not know. Answers with an owned claim or says it does not know.",
      ["question"],
      [%{"question" => "How long do we keep invoices?"}],
      rules: [
        "outcome none means unknown: never present the results as the answer.",
        "A result of type pointer is live data: follow its instruction.",
        "A result with pointers is the criterion: follow each pointer's instruction for the live data.",
        "doors lists an area you cannot read that has knowledge about the question, with its owner and no content: never guess what it hides. Leave a gap for that owner with report_gap (suggestedArea) or ask for access with access request."
      ],
      errors: [{"Sending query", "The question goes in question."}],
      see_also: ["report_gap", "who_knows", "get_claim"]
    )
  end
end

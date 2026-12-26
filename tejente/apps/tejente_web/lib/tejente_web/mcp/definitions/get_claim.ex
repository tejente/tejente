defmodule TejenteWeb.Mcp.Definitions.GetClaim do
  @moduledoc "The `get_claim` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(
        %{
          id: id(),
          includeEvidence:
            Map.put(
              bool(),
              :description,
              "Also give the literal text of the documents the claim was taken from (evidence, not approved)."
            )
        },
        ["id"]
      )

  def description do
    "Read one claim, proposal or note by id: state, owner, source, pointer, about, the phrasings an import generated for it (ADR-039) and why it is not plainly active. A pointer carries an `instruction` in English: it is live data, so read its locator instead of answering with its text. A claim linked to pointers carries `pointers`, each with the `instruction` to reach the live data. Use it to read an inbox item that did not fit in explore to_review. With includeEvidence it also gives the fragments of the documents the claim was taken from: literal text with its document, version, hash and position (and `page`, the position of the page in the file, when the document has pages), labelled as evidence that nobody has approved; use it for the detail the claim summarised, and cite it as the text of that document, never as an affirmation."
  end

  def help do
    one(
      schema(),
      "Read one claim, proposal or note by id.",
      ["id"],
      [%{"id" => claim()}],
      see_also: ["search", "list_claims"]
    )
  end
end

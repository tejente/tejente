defmodule TejenteWeb.Mcp.Definitions.ListImports do
  @moduledoc "The `list_imports` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(%{
        limit: int(1, 100, %{description: "Default 10."}),
        cursor:
          Map.put(str(%{maxLength: 500}), :description, "The nextCursor of the previous page.")
      })

  def description do
    "Documents this key's actor sent, newest first, with their state, counts and what their model calls cost so far in USD (cost: usd, extraction, embeddings, calls; WB10, AI9). 10 a page, up to 100 with limit, with total; pass nextCursor as cursor for the next page."
  end

  def help do
    one(schema(), "The documents being turned into proposals.", [], [%{}],
      rules: [
        "10 a page, up to 100 with limit: pass nextCursor as cursor for the next page.",
        "A failed import says why in error. counts.pagesWithoutText lists the pages of a PDF that had no text and were not read.",
        "counts.joined, when there, is how many times the document said again something already proposed by the same import: each is a citation of that proposal, not a proposal of its own."
      ]
    )
  end
end

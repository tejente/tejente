defmodule TejenteWeb.Mcp.Definitions.ListClaims do
  @moduledoc "The `list_claims` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(%{
      area: id(),
      states: list(enum(~w(active suspect disputed expired historical archived)), 6),
      claimType: enum(claim_types()),
      tag: str(%{maxLength: 50}),
      keywords:
        list(str(%{maxLength: 50}), 10)
        |> Map.put(
          :description,
          "Literal words; each one must appear in the text or the tags (case and accents ignored)."
        ),
      from: date(),
      until: date(),
      limit: int(1, 100, %{description: "Default 20."}),
      cursor: id()
    })
  end

  def description do
    "Every claim you can see, oldest first, to audit, clean or export an area; use search " <>
      "to answer a question. Filter by area, states (default active), claimType, tag, keywords " <>
      "(all must appear) or date (validFrom). Pass `nextCursor` as `cursor` for the next page; proposals are in explore " <>
      "to_review."
  end

  def help do
    one(
      schema(),
      "Every claim you can see, to audit or export; use search to answer a question.",
      [],
      [%{}, %{"area" => "general", "states" => ["active"]}],
      rules: [
        "Pass nextCursor as cursor for the next page.",
        "Proposals are not listed: read them with explore mode to_review."
      ]
    )
  end
end

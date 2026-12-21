defmodule TejenteWeb.Mcp.Definitions.Neighbours do
  @moduledoc "The `neighbours` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(
        %{
          id: id(),
          limit: int(1, 3, %{description: "Claims shown on each side. Default 3."})
        },
        ["id"]
      )

  def description do
    "Look around one claim: the claim, up to three it relies on (up) and three that rely on " <>
      "it (down), each with its link type and state, the rest counted by area, with how many " <>
      "you cannot see (hidden). Use it before acting on a claim or to choose what to read " <>
      "next; it stays small however many rely on it. To see how it reaches another claim use " <>
      "paths; for every dependency down to a depth, " <>
      "external nodes included, use trace; for what to ask or what waits for your review, " <>
      "explore. A claim of type pointer is live data: read it with get_claim and follow its " <>
      "instruction."
  end

  def help do
    one(schema(), "Look around one claim.", ["id"], [%{"id" => claim()}],
      errors: [{"Sending claimId", "The claim goes in id."}]
    )
  end
end

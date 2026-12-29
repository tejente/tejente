defmodule TejenteWeb.Mcp.Definitions.History do
  @moduledoc "The `history` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(%{
        id: id(),
        area: id(),
        at: date(),
        from: date(),
        until: date(),
        includeQueries: bool(),
        openSource: bool()
      })

  def description do
    "How a claim or an area changed over time. Give exactly one of id or area. id also takes a " <>
      "handoff you sent or received. openSource gives the text of a text original; of other files, " <>
      "how to download them from custody. For what changed in everything since a date, use catch_up."
  end

  def help do
    one(
      schema(),
      "How a claim or an area changed over time.",
      [],
      [%{"id" => claim()}, %{"area" => "general"}],
      rules: ["Send exactly one of id or area. id also takes a handoff you sent or received."],
      see_also: ["catch_up", "trace"]
    )
  end
end

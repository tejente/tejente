defmodule TejenteWeb.Mcp.Definitions.Paths do
  @moduledoc "The `paths` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(
        %{
          from: id(),
          to: id(),
          depth: int(1, 10, %{description: "Longest path to look for, in links. Default 10."})
        },
        ["from", "to"]
      )

  def description do
    "Why one claim relies on another: up to three shortest paths from `from` to what it " <>
      "relies on, step by step with area, owner and expiry; each path says how many of its " <>
      "claims are suspect (doubtful) and which expires first (weakest). Paths through claims " <>
      "you cannot see are only counted (hiddenPaths). A path goes one way: if there is none, " <>
      "swap from and to. To see what surrounds one claim use neighbours; to list everything " <>
      "that depends on one, trace; for what to ask or what waits for your review, explore. A " <>
      "claim of type pointer is live data: read it with get_claim and follow its instruction."
  end

  def help do
    one(
      schema(),
      "Why one claim relies on another.",
      ["from", "to"],
      [%{"from" => claim(), "to" => claim()}],
      rules: ["A path goes one way: if there is none, swap from and to."]
    )
  end
end

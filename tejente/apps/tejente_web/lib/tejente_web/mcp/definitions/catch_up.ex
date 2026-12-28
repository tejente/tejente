defmodule TejenteWeb.Mcp.Definitions.CatchUp do
  @moduledoc "The `catch_up` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(%{
      since:
        Map.put(
          date(),
          :description,
          "Date and time with offset: the nextSince you kept. 7 days back without it, at most 90."
        ),
      area: id(),
      limit: int(1, 50, %{description: "With area. Default 20."}),
      cursor:
        str(%{
          maxLength: 1000,
          description:
            "The nextCursor of the last page. It carries since: another one is refused."
        })
    })
  end

  def description do
    "What changed in the claims since a date: new, changed, moved, in doubt, disputed, expired, archived " <>
      "and valid again, comparing each claim then and now. Use it when you kept a date from last time or " <>
      "your person asks what is new. Without area, a summary with the 10 most important and nextSince: keep " <>
      "it and send it as since the next time: a change may come twice. With area, its changes in " <>
      "pages. What only your own key changed is left out. It only reads; what waits for you to act is in pending."
  end

  def help do
    one(
      schema(),
      "What changed in the claims you read since a date.",
      [],
      [
        %{},
        %{"since" => "2026-12-21T09:00:00Z"},
        %{"since" => "2026-12-21T09:00:00Z", "area" => "general"}
      ],
      rules: [
        "Keep the nextSince of the summary and send it as since the next time. The detail of an area gives none: taken from it, the changes of other areas would be lost.",
        "nextSince goes a few minutes back, so that nothing saved meanwhile is lost: a change may come twice.",
        "A claim is told once, by its most important change; also lists the others. A renewal, tags and links are not changes.",
        "What was changed and put back is not told, except when it happened just after since: you may have been told the change, so you are told it was taken back.",
        "It tells what you read today: a claim from an area you do not read comes as new, one that left to it is not mentioned, and an area opened to you is not told whole.",
        "What only your key changed is left out; changes by your person, their other agents or the system are told.",
        "Long texts are cut in the summary (cut: true): the detail or get_claim give them whole.",
        "Only claims: handoffs, works and proposals that wait are in pending."
      ],
      errors: [
        {"Sending a day alone",
         "since is a date and time with offset, e.g. 2026-12-21T00:00:00Z."}
      ],
      see_also: ["history", "pending", "get_claim"]
    )
  end
end

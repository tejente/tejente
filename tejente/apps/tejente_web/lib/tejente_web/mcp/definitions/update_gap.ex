defmodule TejenteWeb.Mcp.Definitions.UpdateGap do
  @moduledoc "The `update_gap` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        ids: list(id(), 50) |> Map.put(:minItems, 1),
        action: enum(~w(assign)),
        area: id()
      },
      ["requestId", "ids", "action", "area"]
    )
  end

  def description do
    "Give a gap without an area the area it belongs to, so its owner can decide it; a gap with no area is refused by decide close_gap. ids is a list of gap ids, e.g. [\"gap_…\"]. Close it afterwards with decide."
  end

  def help do
    many(
      "Assign gaps to an area.",
      "action",
      [
        act("assign", "Give the gaps to an area.", ~w(requestId ids action area), [], %{
          "requestId" => rid(),
          "ids" => ["gap_<id>"],
          "action" => "assign",
          "area" => "general"
        })
      ],
      []
    )
  end
end

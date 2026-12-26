defmodule TejenteWeb.Mcp.Definitions.MoveClaim do
  @moduledoc "The `move_claim` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        id: id(),
        area: id(),
        reason: text(2000)
      },
      ["requestId", "id", "area", "reason"]
    )
  end

  def description do
    "Move a claim to another area or sub-area, keeping its id, text, source, links, subscriptions and history: only its area, owner and version change. A destination that is open applies it at once (status moved); a reviewed or protected one queues a move proposal for its owner, who approves or rejects it with decide (status queued, proposalId). A claim you cannot see answers not_found and an area you cannot see area_not_found. Leaving a protected area is for its owner. Only active, suspect or expired claims move. A reason is required."
  end

  def help do
    one(
      schema(),
      "Move a claim to another area.",
      ~w(requestId id area reason),
      [
        %{"requestId" => rid(), "id" => claim(), "area" => "general", "reason" => "Wrong area."}
      ]
    )
  end
end

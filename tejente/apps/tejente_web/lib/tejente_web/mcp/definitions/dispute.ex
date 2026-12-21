defmodule TejenteWeb.Mcp.Definitions.Dispute do
  @moduledoc "The `dispute` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        id: id(),
        type: enum(~w(contradiction doubtful duplicate)),
        reason: text(2000),
        against: id()
      },
      ["requestId", "id", "type", "reason"]
    )
  end

  def description do
    "Flag a claim as doubtful, contradicting another or duplicating it, even without the correction."
  end

  def help do
    one(
      schema(),
      "Say that a claim is contradicted, doubtful or duplicated.",
      ~w(requestId id type reason),
      [
        %{
          "requestId" => rid(),
          "id" => claim(),
          "type" => "doubtful",
          "reason" => "The contract changed."
        }
      ]
    )
  end
end

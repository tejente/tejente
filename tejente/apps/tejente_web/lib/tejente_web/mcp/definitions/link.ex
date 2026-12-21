defmodule TejenteWeb.Mcp.Definitions.Link do
  @moduledoc "The `link` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        from: id(),
        to: id(),
        type: enum(~w(depends_on uses applies))
      },
      ["requestId", "from", "to", "type"]
    )
  end

  def description do
    "Declare that a claim, or an external node such as a project, depends on a claim. " <>
      "type is depends_on, uses or applies."
  end

  def help do
    one(
      schema(),
      "Say that one claim depends on, uses or applies another.",
      ~w(requestId from to type),
      [%{"requestId" => rid(), "from" => claim(), "to" => claim(), "type" => "depends_on"}],
      rules: ["from is the dependent claim."]
    )
  end
end

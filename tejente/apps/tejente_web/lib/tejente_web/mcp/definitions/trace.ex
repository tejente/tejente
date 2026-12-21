defmodule TejenteWeb.Mcp.Definitions.Trace do
  @moduledoc "The `trace` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(
        %{
          id: id(),
          direction: enum(~w(up down both)),
          depth: int(1, 10),
          types: list(enum(~w(depends_on uses applies translates)), 4)
        },
        ["id"]
      )

  def description do
    "What depends on a claim (down) or what it depends on (up)."
  end

  def help do
    one(schema(), "What depends on a claim (down) or what it depends on (up).", ["id"], [
      %{"id" => claim(), "direction" => "down"}
    ])
  end
end

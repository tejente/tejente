defmodule TejenteWeb.Mcp.Definitions.ListSubscriptions do
  @moduledoc "The `list_subscriptions` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema, do: obj(%{})

  def description do
    "What you follow: id, target, events and end of each of your subscriptions. Cancel one " <>
      "with subscribe and `cancel` = its id."
  end

  def help do
    one(schema(), "What you follow.", [], [%{}], see_also: ["subscribe"])
  end
end

defmodule TejenteWeb.Mcp.Definitions.Help do
  @moduledoc "The `help` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema, do: obj(%{tool: str(), action: str()})

  def description do
    "How to call the tools of this network. Call it before using a tool for the first time, or " <>
      "when a call fails with invalid_input. help {} lists the tools; " <>
      ~s(help {"tool": "custody"} explains one; help {"tool": "custody", "action": "deposit"} ) <>
      "explains one action, with an example that works."
  end

  def help do
    one(schema(), "Explains how to call the tools of this network.", [], [
      %{},
      %{"tool" => "custody", "action" => "deposit"}
    ])
  end
end

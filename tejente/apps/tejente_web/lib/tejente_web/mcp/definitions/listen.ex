defmodule TejenteWeb.Mcp.Definitions.Listen do
  @moduledoc "The `listen` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        action: enum(~w(install start)),
        client: enum(~w(claude-code other)),
        minutes: int(1, 60, %{description: "start: how long to listen. Default 60."})
      },
      ["action"]
    )
  end

  def description do
    "Wait for a handoff without spending tokens: a background command that ends, and wakes " <>
      "you, when something is handed to you. action install (first time) gives the script and " <>
      "the steps; action start gives a temporary token and the command. Ask the person before " <>
      "running it."
  end

  def help do
    many(
      "Wait for a handoff without spending tokens: a background command that wakes you.",
      "action",
      [
        act("install", "The script and the steps, the first time.", ["action"], ~w(client), %{
          "action" => "install"
        }),
        act("start", "A temporary token and the command.", ["action"], ~w(minutes), %{
          "action" => "start",
          "minutes" => 60
        })
      ],
      rules: [
        "Ask the person before saving or running anything.",
        "Run the command in the background and do not poll it."
      ],
      see_also: ["handoff"]
    )
  end
end

defmodule TejenteWeb.Mcp.Definitions.Whoami do
  @moduledoc "The `whoami` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema, do: obj(%{})

  def description do
    "Who the API key identifies in this network and what it may do. When you connect, then call " <>
      "pending with summary: true to see what waits for you."
  end

  def help do
    one(schema(), "Who your API key is in this network and what it may do.", [], [%{}],
      rules: [
        "When you connect, call pending with summary true to see what waits for you.",
        "onboarding, present only when there is something to offer: next (first_answer, second_person or orientation) and an instruction. Offer it once; if your person says no, call onboarding with action decline.",
        "pending, present when something waits, gives only how much and the type of the most urgent: call pending for the list.",
        "networkSkill, for a key that reads skills: name, latestVersion and carriedVersion of the network skill. With an instruction, ask your person before calling skill setup; if they say no, call skill setup with declined: true."
      ],
      see_also: ["pending"]
    )
  end
end

defmodule TejenteWeb.Mcp.Definitions.Onboarding do
  @moduledoc "The `onboarding` tool: what a client is told about it (ADR-096, ADR-130)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema, do: obj(%{action: enum(~w(guide decline))}, ["action"])

  def description do
    "The guide to the first steps in this network. Use it when your person asks where to start or how the " <>
      "network works, or when whoami offers it. action guide gives the guide for who you are and where the " <>
      "network is (next: first_answer, second_person or done); it always works. action decline records that " <>
      "your person does not want to be offered it, for all their agents; asking for the guide later is still " <>
      "possible."
  end

  def help do
    many(
      "The guide to the first steps in this network: where to start, how it works.",
      "action",
      [
        act(
          "guide",
          "The guide for you, administrator or member, and where the network is: first_answer, second_person or done. It records that your person read it.",
          ["action"],
          [],
          %{"action" => "guide"}
        ),
        act(
          "decline",
          "Your person does not want to be offered it: whoami stops offering it to all their agents. Repeating it changes nothing.",
          ["action"],
          [],
          %{"action" => "decline"}
        )
      ],
      rules: [
        "Offer it once, in your person's language, and do not interrupt what they bring.",
        "guide does not undo a decline: whoami stays silent.",
        "Nothing about progress is stored: it is worked out from the searches that were answered and that you can read."
      ],
      see_also: ["whoami"]
    )
  end
end

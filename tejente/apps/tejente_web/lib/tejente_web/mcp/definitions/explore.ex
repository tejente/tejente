defmodule TejenteWeb.Mcp.Definitions.Explore do
  @moduledoc "The `explore` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(
        %{
          mode: enum(~w(answerable likely_gaps popular for_me to_review)),
          areas: ids(),
          context: %{type: "string", maxLength: 500},
          limit: int(1, 100, %{description: "Default 5. At most 20; 100 in to_review."}),
          list:
            Map.put(
              enum(
                ~w(proposals disputes gaps predicted skill_versions pointers pointer_revisions access)
              ),
              :description,
              "to_review only: the list to page through. Default proposals."
            ),
          cursor:
            Map.put(
              text(200),
              :description,
              "to_review only: the `nextCursor` of that list from the previous page."
            )
        },
        ["mode"]
      )

  def description do
    "Questions instead of answers. mode is required: answerable, likely_gaps, popular, for_me or to_review. answerable: what the network answers well. likely_gaps: what it should answer and cannot. popular: what people ask. for_me: the same for your areas. to_review: what you have pending to decide (proposals, disputes, open and predicted gaps, skillVersions: skill versions waiting for your approval, decided with decide by their skillv_ id, and pointers and pointerRevisions: pointers and changes of their instructions waiting for you, decided with decide by their pointer_ and ptrr_ ids; access: pending access requests of your areas, with who, what for, level and end, decided with decide by their areq_ id; a gap with possibleAnswer may already be covered, and may carry contexts, why it was asked, and mayKnow, members who may know). Each list is cut at limit (default 5, up to 100): totals counts them all; to read the rest pass list (proposals, disputes, gaps, predicted, skill_versions, pointers, pointer_revisions or access) and the nextCursor of that list as cursor, until nextCursor is absent."
  end

  def help do
    many(
      "Questions instead of answers: what the network knows, lacks or has to review.",
      "mode",
      [
        explore("answerable", "What the network answers well."),
        explore("likely_gaps", "What it should answer and cannot."),
        explore("popular", "What people ask."),
        act(
          "for_me",
          "The same for your areas, ranked by closeness to context.",
          ["mode"],
          ~w(areas context limit),
          %{"mode" => "for_me"}
        ),
        act(
          "to_review",
          "What you have pending to decide.",
          ["mode"],
          ~w(areas limit list cursor),
          %{"mode" => "to_review"}
        )
      ],
      rules: ["list and cursor only work with to_review, and context only with for_me."],
      errors: [{"Sending no mode", "mode is required."}],
      see_also: ["decide", "update_gap"]
    )
  end

  defp explore(mode, does),
    do: act(mode, does, ["mode"], ~w(areas limit), %{"mode" => mode})
end

defmodule TejenteWeb.Mcp.Definitions.ListAreas do
  @moduledoc "The `list_areas` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema,
    do:
      obj(%{
        action: diagram_action(),
        language: diagram_language(),
        root: id(),
        depth: int(0, 10, %{description: "Levels of sub-areas. Default 1."}),
        includePolicy: bool()
      })

  def description do
    "Areas of knowledge you can see, with owner, write policy, counts and, when set, the " <>
      "description of what each one is for and what to store in it. action diagram answers the map as " <>
      "a picture to show your person, with a link."
  end

  def help do
    many(
      "The areas of knowledge you can see, with owner and write policy.",
      "action",
      [
        %{
          name: nil,
          does: "Without action: the areas.",
          required: [],
          optional: ~w(root depth includePolicy),
          examples: [%{}, %{"depth" => 3}]
        },
        act(
          "diagram",
          "The map as a picture to show your person, with a link.",
          ["action"],
          ~w(language root depth),
          %{"action" => "diagram", "language" => "es"}
        )
      ],
      rules: [
        "action diagram answers a PNG of the map (areas and sub-areas with owner, active claims, open gaps and, with knowledge.work.read, open works) and a url that draws it again for 5 minutes. root and depth apply; language: en (default) or es.",
        "An area you cannot read but that is discoverable is listed as a door: id, owner, description and visibility discoverable, with no counts and no content. An invisible area is not there."
      ]
    )
  end
end

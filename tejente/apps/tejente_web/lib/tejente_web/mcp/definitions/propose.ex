defmodule TejenteWeb.Mcp.Definitions.Propose do
  @moduledoc "The `propose` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        type: enum(~w(new change note translation pointer)),
        area: id(),
        text: text(4000),
        source:
          obj(
            %{
              location: text(2000),
              mode: enum(~w(reference hybrid)),
              excerpt: %{type: "string", maxLength: 8000},
              official: bool(),
              file: file()
            },
            ["location"]
          ),
        claimType: enum(claim_types()),
        about: id(),
        pointer: obj(%{system: str(), locator: str()}, ["system", "locator"]),
        scope: scope(),
        context: ids(20),
        tags: tags(),
        validUntil: date(),
        visibility: visibility(),
        resolvesGap: id(),
        dryRun: bool()
      },
      ["requestId", "type", "area", "text", "source"]
    )
  end

  def description do
    "Propose new knowledge, a change to a claim, a note or a translation. Read the " <>
      "description of the area in list_areas first: it says what belongs there. Open areas publish it; the others queue it for the area owner. Use dryRun to check it first: if it shows " <>
      "possibleDuplicate, or a claim in similar says the same, propose type change about it " <>
      "instead of a new one. The type pointer is no longer proposed: use the pointer tool."
  end

  def help do
    one(
      schema(),
      "Propose one piece of knowledge to an area.",
      ~w(requestId type area text source),
      [
        %{
          "requestId" => rid(),
          "type" => "new",
          "area" => "general",
          "text" => "Invoices are kept for six years.",
          "source" => %{"location" => "drive://finance.md"}
        }
      ],
      rules: [
        "One statement per call. source.location says where it comes from.",
        "The policy of the area decides whether it is published or waits for review.",
        "dryRun true checks without writing.",
        "suggestedPointers (also with dryRun) are up to 3 pointers that fit the text. Nothing is linked: the owner of the pointer's area links one with pointer link."
      ],
      errors: [{"Sending title", "The knowledge goes in text."}],
      see_also: ["ingest", "list_areas"]
    )
  end
end

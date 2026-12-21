defmodule TejenteWeb.Mcp.Definitions.Ingest do
  @moduledoc "The `ingest` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        area: id(),
        source: obj(%{location: text(2000), file: file(), official: bool()}),
        documentId:
          Map.put(
            id(),
            :description,
            "A document in custody, instead of source.file (see custody)."
          ),
        version: int(1, 1_000_000),
        mode: enum(~w(once pre_extracted)),
        extract: bool(),
        documentState: enum(~w(approved draft)),
        context: ids(20),
        effectiveDate: date(),
        linkTo: id(),
        claims:
          list(
            obj(
              %{
                text: text(1000),
                excerpt: text(1000),
                excerptFingerprint: %{type: "string", pattern: "^sha256:[0-9a-f]{64}$"},
                claimType: enum(claim_types()),
                tags: tags(),
                links:
                  list(
                    obj(
                      %{
                        to: %{
                          description:
                            "The position (from 0) of another claim of this call, or the id of a claim of the network you can see.",
                          oneOf: [int(0, 199), id()]
                        },
                        type: enum(~w(depends_on uses applies)),
                        reason: text(200)
                      },
                      ["to", "type"]
                    ),
                    3
                  )
              },
              ["text", "excerpt", "excerptFingerprint"]
            ),
            200
          )
      },
      ["requestId", "area"]
    )
  end

  def description do
    "Turn a document into proposals for review: nothing imported is published directly. Send the file, a documentId kept with custody, or claims you already extracted (mode pre_extracted), each of which may bring up to three links (to the position of another claim of the call, or to the id of a claim you can see). The work runs in the background; owners are notified. Proposals carry the links the ingest suggested: read them in explore to_review."
  end

  def help do
    one(
      schema(),
      "Turn a document into proposals for review.",
      ~w(requestId area),
      [
        %{
          "requestId" => rid(),
          "area" => "general",
          "documentId" => "document_<id>"
        }
      ],
      rules: [
        "Give the content as source.file, documentId (kept with custody) or claims with mode pre_extracted.",
        "It runs in the background: follow it with list_imports."
      ],
      see_also: ["custody", "list_imports"]
    )
  end
end

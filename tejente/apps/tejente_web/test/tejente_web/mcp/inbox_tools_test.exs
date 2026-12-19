defmodule TejenteWeb.Mcp.InboxToolsTest do
  # Inbox administration through MCP (ADR-037): read one item, follow a document and
  # give a gap an area so its owner can decide it.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @owner_permissions ~w(
    knowledge.area.read
    knowledge.claim.read
    knowledge.claim.explore
    knowledge.claim.decide
    knowledge.claim.propose
  )

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("inbox"), areas())

    tokens = %{
      "owner" => member(network, "marta", :person, ["role:partner"], @owner_permissions),
      "reader" =>
        member(network, "ana", :person, [], ~w(knowledge.claim.read knowledge.claim.explore)),
      "writer" =>
        member(network, "luis", :person, [], ~w(knowledge.claim.read knowledge.claim.ingest))
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network}
  end

  test "IB1 get_claim reads a proposal that the inbox already listed", %{call: call} do
    %{body: %{"claimId" => id}} =
      call.("owner", "propose", %{
        "requestId" => unique("req"),
        "type" => "new",
        "area" => "regulations",
        "text" => "The fire certificate is signed by the technical architect.",
        "source" => %{
          "location" => "drive://minutes/2026-12-01.pdf",
          "excerpt" => "The fire certificate is signed by the technical architect.",
          "official" => true
        }
      })

    assert %{error?: false, body: %{"id" => ^id, "state" => "proposed"}} =
             call.("owner", "get_claim", %{"id" => id})
  end

  test "IB1 get_claim never reveals a claim that does not exist here", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
             call.("owner", "get_claim", %{"id" => "claim_00000000-0000-4000-8000-000000000000"})
  end

  test "IB2 list_imports returns this actor's documents and needs the ingest capability", %{
    call: call
  } do
    assert %{error?: false, body: %{"imports" => []}} = call.("writer", "list_imports", %{})

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("reader", "list_imports", %{})

    assert message =~ "knowledge.claim.ingest"
  end

  test "IB3 update_gap gives a gap an area and then decide closes it", %{call: call} do
    q = "Who signs the final completion certificate?"

    assert %{error?: false} = call.("owner", "search", %{"question" => q})
    assert %{error?: false} = call.("owner", "search", %{"question" => q})

    %{body: %{"items" => items}} = call.("owner", "explore", %{"mode" => "likely_gaps"})
    gap = hd(items)["gapId"]
    assert gap

    assert %{error?: false, body: %{"results" => [%{"ok" => true}]}} =
             call.("owner", "update_gap", %{
               "requestId" => unique("req"),
               "ids" => [gap],
               "action" => "assign",
               "area" => "projects"
             })

    assert %{error?: false, body: %{"results" => [%{"id" => ^gap, "ok" => true}]}} =
             call.("owner", "decide", %{
               "requestId" => unique("req"),
               "ids" => [gap],
               "action" => "close_gap",
               "closeReason" => "not_applicable",
               "reason" => "not ours"
             })
  end

  test "IB3 update_gap needs the decide capability", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("reader", "update_gap", %{
               "requestId" => unique("req"),
               "ids" => ["gap_1"],
               "action" => "assign",
               "area" => "projects"
             })

    assert message =~ "knowledge.claim.decide"
  end

  test "GP4 expect_questions declares what an area should answer, marked and with nobody asking",
       %{
         call: call
       } do
    q = "Which supplier lays the stone paving?"

    assert %{error?: false, body: %{"created" => [%{"gapId" => gap}], "skipped" => []}} =
             call.("owner", "expect_questions", %{
               "requestId" => unique("req"),
               "area" => "projects",
               "questions" => [q]
             })

    %{body: review} = call.("owner", "explore", %{"mode" => "to_review"})

    assert %{"id" => ^gap, "origin" => "declared", "count" => 0, "roles" => 0} =
             Enum.find(review["predicted"], &(&1["id"] == gap))

    %{body: %{"areas" => areas}} = call.("owner", "list_areas", %{})
    assert %{"counts" => %{"declaredGaps" => 1}} = Enum.find(areas, &(&1["id"] == "projects"))

    # nobody who does not own the area may declare for it
    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.("writer", "expect_questions", %{
               "requestId" => unique("req"),
               "area" => "projects",
               "questions" => ["Another?"]
             })
  end
end

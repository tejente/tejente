defmodule TejenteWeb.Mcp.WorkflowToolsTest do
  # The `workflow` tool as an MCP client uses it, over HTTP, in a network of simulation this test creates
  # (WF1–WF11, ADR-080). The first test is the manual check of SPRINT-061.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.ApiKeyProfiles

  @areas [
    %{"id" => "offers", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("wf"), @areas)
    # a role of the catalog that nobody holds yet
    seed_roles(network, ["role:sales-lead"])

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "ana" => member(network, "ana", :person, ["role:employee"]),
      # a key from before the workflow capabilities existed
      "old" =>
        member(network, "old", :person, ["role:employee"], [
          "knowledge.claim.read",
          "knowledge.work.read",
          "knowledge.work.write"
        ])
    }

    tool = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, tool: tool}
  end

  # the agreed example: draft, review (yes/no), rework, send
  defp phases do
    [
      %{
        "name" => "Draft",
        "responsible" => %{"agentOf" => "pedro"},
        "closes" => "A draft of the offer",
        "workTitle" => "Draft the offer for {case}",
        "workDescription" => "Use the price list.",
        "next" => "Review",
        "expectedTime" => "P3D"
      },
      %{
        "name" => "Review",
        "responsible" => %{"role" => "role:sales-lead"},
        "closes" => "Is it good to send?",
        "workTitle" => "Review the offer for {case}",
        "requiresApproval" => true,
        "branches" => [
          %{"answer" => "yes", "to" => "Send"},
          %{"answer" => "no", "to" => "Rework"}
        ]
      },
      %{
        "name" => "Rework",
        "responsible" => %{"agentOf" => "pedro"},
        "closes" => "The fixes",
        "workTitle" => "Rework the offer for {case}",
        "blockedExit" => "Review",
        "next" => "Send"
      },
      %{
        "name" => "Send",
        "responsible" => %{"person" => "marta"},
        "closes" => "Sent to the client",
        "workTitle" => "Send the offer to {case}"
      }
    ]
  end

  defp create(tool, who, fields \\ %{}) do
    tool.(
      who,
      "workflow",
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("c"),
          "area" => "offers",
          "name" => "Proposals",
          "phases" => phases()
        },
        fields
      )
    )
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => error}} = result
    error
  end

  defp decide(tool, who, id, action, extra \\ %{}) do
    args = Map.merge(%{"requestId" => unique("d"), "ids" => [id], "action" => action}, extra)
    %{"results" => [result]} = ok(tool.(who, "decide", args))
    result
  end

  defp get(tool, who, id), do: tool.(who, "workflow", %{"action" => "get", "id" => id})

  defp pending_items(tool, who) do
    ok(tool.(who, "pending", %{"types" => ["workflow"]}))
    |> Map.get("groups", [])
    |> Enum.flat_map(& &1["items"])
  end

  test "WF1 an agent creates the four-phase proposal, the owner approves, get returns it", %{
    tool: tool
  } do
    created = ok(create(tool, "pedro"))

    assert %{
             "workflowId" => id,
             "versionId" => "wfv_" <> _ = v1,
             "version" => 1,
             "state" => "proposed"
           } = created

    before = ok(get(tool, "pedro", id))
    refute Map.has_key?(before, "phases")
    assert length(before["pending"]["phases"]) == 4
    assert refused(get(tool, "ana", id))["code"] == "not_found"

    assert [%{"id" => ^v1, "type" => "workflow", "closesWith" => %{"tool" => "decide"}}] =
             pending_items(tool, "marta")

    assert pending_items(tool, "pedro") == []

    assert %{"ok" => true} = decide(tool, "marta", v1, "approve")

    view = ok(get(tool, "ana", id))
    assert view["version"] == 1
    assert view["state"] == "active"
    assert Enum.map(view["phases"], & &1["name"]) == ["Draft", "Review", "Rework", "Send"]

    [draft, review, rework, _send] = view["phases"]
    assert draft["responsible"] == %{"agentOf" => "pedro"}
    assert draft["workTitle"] == "Draft the offer for {case}"
    assert draft["expectedTime"] == "P3D"
    assert review["requiresApproval"] == true

    assert review["branches"] == [
             %{"answer" => "yes", "to" => "Send"},
             %{"answer" => "no", "to" => "Rework"}
           ]

    assert rework["blockedExit"] == "Review"
    assert pending_items(tool, "marta") == []

    assert %{"workflows" => [%{"id" => ^id, "version" => 1, "phases" => 4}]} =
             ok(tool.("ana", "workflow", %{"action" => "list"}))

    # what get serves can be sent back in an update
    assert %{"version" => 2} =
             ok(
               tool.("pedro", "workflow", %{
                 "action" => "update",
                 "requestId" => unique("u"),
                 "id" => id,
                 "phases" => view["phases"]
               })
             )
  end

  test "WF2 an update waits and a rejection leaves the live version", %{tool: tool} do
    %{"workflowId" => id, "versionId" => v1} = ok(create(tool, "pedro"))
    decide(tool, "marta", v1, "approve")

    %{"versionId" => v2} =
      ok(
        tool.("pedro", "workflow", %{
          "action" => "update",
          "requestId" => unique("u"),
          "id" => id,
          "name" => "Offers"
        })
      )

    assert %{"name" => "Proposals", "version" => 1, "pending" => %{"name" => "Offers"}} =
             ok(get(tool, "marta", id))

    assert %{"ok" => true} = decide(tool, "marta", v2, "reject", %{"reason" => "Keep it"})
    after_reject = ok(get(tool, "marta", id))
    assert %{"name" => "Proposals", "version" => 1} = after_reject
    refute Map.has_key?(after_reject, "pending")
  end

  test "WF3 a refusal names the phase, also for a role nobody has", %{tool: tool} do
    [draft | rest] = phases()
    bad = [%{draft | "responsible" => %{"role" => "role:ghost"}} | rest]

    error = refused(create(tool, "pedro", %{"phases" => bad}))
    assert error["code"] == "invalid_workflow"
    assert error["message"] =~ ~s(Phase "Draft")
    assert error["message"] =~ "role:ghost does not exist"

    lost = phases() ++ [%{List.last(phases()) | "name" => "Orphan"}]
    assert refused(create(tool, "pedro", %{"phases" => lost}))["message"] =~ ~s(Phase "Orphan")

    typo = [Map.put(draft, "responsable", "pedro") | rest]
    assert refused(create(tool, "pedro", %{"phases" => typo}))["code"] == "invalid_input"
  end

  test "WF4 a second workflow of the area is refused", %{tool: tool} do
    %{"workflowId" => id} = ok(create(tool, "pedro"))
    error = refused(create(tool, "marta"))
    assert error["code"] == "workflow_exists"
    assert error["message"] =~ id
  end

  test "WF5 who does not see the area does not learn the workflow exists", %{tool: tool} do
    %{"workflowId" => id, "versionId" => v1} = ok(create(tool, "marta", %{"area" => "secret"}))
    decide(tool, "marta", v1, "approve")

    missing = "workflow_" <> Ecto.UUID.generate()

    assert refused(get(tool, "pedro", id))["message"] ==
             String.replace(refused(get(tool, "pedro", missing))["message"], missing, id)

    by_area = tool.("pedro", "workflow", %{"action" => "get", "area" => "secret"})
    assert refused(by_area)["code"] == "area_not_found"
    assert ok(tool.("pedro", "workflow", %{"action" => "list"}))["workflows"] == []

    assert %{"ok" => false, "error" => %{"code" => "not_found"}} =
             decide(tool, "pedro", v1, "approve")
  end

  test "WF7 the owner archives it", %{tool: tool} do
    %{"workflowId" => id, "versionId" => v1} = ok(create(tool, "pedro"))
    decide(tool, "marta", v1, "approve")

    args = %{"action" => "archive", "requestId" => unique("a"), "id" => id, "reason" => "Gone"}
    assert refused(tool.("pedro", "workflow", args))["code"] == "forbidden"
    assert %{"state" => "archived"} = ok(tool.("marta", "workflow", args))
    refute Map.has_key?(ok(get(tool, "ana", id)), "phases")
  end

  test "WF11 the capabilities are new: no existing key gains them", %{tool: tool} do
    assert refused(tool.("old", "workflow", %{"action" => "list"}))["code"] == "forbidden"
    assert refused(create(tool, "old"))["code"] == "forbidden"

    assert "knowledge.workflow.read" in ApiKeyProfiles.permissions("read", false)
    refute "knowledge.workflow.write" in ApiKeyProfiles.permissions("read", false)
    assert "knowledge.workflow.write" in ApiKeyProfiles.permissions("write", false)

    assert ApiKeyProfiles.permission_label("knowledge.workflow.write") !=
             "knowledge.workflow.write"
  end

  test "WF11 a call says which fields it needs", %{tool: tool} do
    error =
      refused(tool.("pedro", "workflow", %{"action" => "create", "requestId" => unique("c")}))

    assert error["code"] == "invalid_input"
    assert error["message"] =~ "create needs area"
    assert error["message"] =~ "create needs phases"
  end
end

defmodule TejenteWeb.Mcp.CaseToolsTest do
  # The acceptance of SPRINT-062 as two agents use it, over MCP, in a network of simulation this test creates
  # (WF12–WF24, ADR-081). It stands for the manual check of the sprint.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [
    %{"id" => "offers", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{"id" => "ops", "owner" => "role:partner", "policy" => %{"level" => "open"}}
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("case"), @areas)
    seed_roles(network, ["role:sales-lead"])

    writer = [
      "knowledge.claim.read",
      "knowledge.work.read",
      "knowledge.work.write",
      "knowledge.workflow.read",
      "knowledge.handoff.read",
      "knowledge.handoff.write",
      "knowledge.pending.read"
    ]

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      # two agents of different people: one drafts, one reviews
      "pedro" => member(network, "pedro", :person, ["role:employee"], writer),
      "lead" =>
        member(
          network,
          "lead",
          :person,
          ["role:sales-lead"],
          writer ++ ["knowledge.claim.decide"]
        ),
      "lead2" => member(network, "lead2", :person, ["role:sales-lead"], writer),
      "old" => member(network, "old", :person, ["role:employee"], ["knowledge.work.read"])
    }

    tool = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    workflow!(tool)
    {:ok, tool: tool, port: port, network: network}
  end

  defp workflow!(tool) do
    phases = [
      %{
        "name" => "Draft",
        "responsible" => %{"person" => "marta"},
        "closes" => "A draft of the offer",
        "workTitle" => "Draft the offer for {case}",
        "next" => "Review"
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
        "responsible" => %{"person" => "marta"},
        "closes" => "The fixes",
        "workTitle" => "Rework the offer for {case}",
        "next" => "Send"
      },
      %{
        "name" => "Send",
        "responsible" => %{"person" => "marta"},
        "closes" => "Sent to the client",
        "workTitle" => "Send the offer to {case}"
      }
    ]

    created =
      ok(
        tool.("marta", "workflow", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => "offers",
          "name" => "Proposals",
          "phases" => phases
        })
      )

    ok(
      tool.("marta", "decide", %{
        "requestId" => unique("d"),
        "ids" => [created["versionId"]],
        "action" => "approve"
      })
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

  defp start(tool, who \\ "pedro", name \\ "Acme") do
    ok(
      tool.(who, "workflow", %{
        "action" => "case-start",
        "requestId" => unique("s"),
        "area" => "offers",
        "name" => name
      })
    )
  end

  defp close(tool, who, id, extra \\ %{}) do
    tool.(
      who,
      "work",
      Map.merge(
        %{
          "action" => "close",
          "requestId" => unique("x"),
          "id" => id,
          "outcome" => "done",
          "reason" => "Ready."
        },
        extra
      )
    )
  end

  defp take(tool, who, id),
    do:
      tool.(who, "work", %{
        "action" => "update",
        "requestId" => unique("t"),
        "id" => id,
        "state" => "in_progress"
      })

  defp case_get(tool, who, id),
    do: ok(tool.(who, "workflow", %{"action" => "case-get", "id" => id}))

  defp work_ids(tool, who) do
    ok(tool.(who, "pending", %{"types" => ["work"]}))
    |> Map.get("groups", [])
    |> Enum.flat_map(& &1["items"])
    |> Enum.map(& &1["id"])
  end

  test "WF13 WF14 WF15 WF16 WF21 a case runs to the end with two agents", %{tool: tool} do
    started = start(tool)
    assert %{"phase" => "Draft", "version" => 1} = started
    assert [%{"to" => "marta", "status" => "sent"}] = started["handoffs"]

    first = ok(close(tool, "marta", started["workId"]))
    assert %{"phase" => "Review", "nextWorkId" => review} = first["case"]
    assert [%{"to" => "role:sales-lead", "status" => "sent"}] = first["handoffs"]
    assert review in work_ids(tool, "lead")
    assert review in work_ids(tool, "lead2")

    ok(take(tool, "lead", review))
    assert %{"code" => "work_claimed"} = refused(take(tool, "lead2", review))
    refute review in work_ids(tool, "lead2")

    asks = ok(tool.("lead", "work", %{"action" => "get", "id" => review}))["case"]
    assert asks["branches"] == ["yes", "no"]
    assert asks["requiresApproval"]

    assert %{"code" => "branch_required"} = refused(close(tool, "lead", review))

    second = ok(close(tool, "lead", review, %{"branch" => "yes"}))
    assert %{"phase" => "Send", "nextWorkId" => send_id} = second["case"]
    assert ok(close(tool, "marta", send_id))["case"]["state"] == "done"

    done = case_get(tool, "pedro", started["caseId"])
    assert done["state"] == "done"

    assert Enum.map(done["steps"], &{&1["phase"], &1["closedBy"]}) == [
             {"Draft", "marta"},
             {"Review", "lead"},
             {"Send", "marta"}
           ]

    assert Enum.all?(done["steps"], &is_integer(&1["durationSeconds"]))
    assert Enum.at(done["steps"], 1)["approvedBy"] == "lead"
    assert Enum.at(done["steps"], 1)["approvedAt"]

    assert %{"workflows" => [%{"done" => 1, "open" => 0}]} =
             ok(tool.("pedro", "workflow", %{"action" => "status"}))

    assert %{"total" => 1} =
             ok(tool.("pedro", "workflow", %{"action" => "case-search", "states" => ["done"]}))
  end

  test "WF16 a key that may not decide cannot close an approval phase", %{tool: tool} do
    started = start(tool)
    %{"case" => %{"nextWorkId" => review}} = ok(close(tool, "marta", started["workId"]))
    ok(take(tool, "lead2", review))

    assert %{"code" => "approval_required"} =
             refused(close(tool, "lead2", review, %{"branch" => "yes"}))

    assert case_get(tool, "marta", started["caseId"])["phase"] == "Review"
  end

  test "WF13 two closings at the same time create one next work", %{tool: tool} do
    for n <- 1..5 do
      started = start(tool, "pedro", "Acme #{n}")

      results =
        1..3
        |> Task.async_stream(fn _ -> close(tool, "marta", started["workId"]) end,
          max_concurrency: 3,
          timeout: 30_000
        )
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &(not &1.error?)) == 1
      assert [_, _] = case_get(tool, "marta", started["caseId"])["steps"]
    end

    works = ok(tool.("marta", "work", %{"action" => "search"}))
    assert works["total"] == 10
  end

  test "WF19 WF20 attach and cancel", %{tool: tool} do
    started = start(tool)

    assert %{"code" => "link_not_found"} =
             refused(
               tool.("pedro", "workflow", %{
                 "action" => "case-attach",
                 "requestId" => unique("a"),
                 "id" => started["caseId"],
                 "target" => %{"type" => "claim", "id" => "claim_missing"}
               })
             )

    cancelled =
      ok(
        tool.("marta", "workflow", %{
          "action" => "case-cancel",
          "requestId" => unique("k"),
          "id" => started["caseId"],
          "reason" => "The client left."
        })
      )

    assert cancelled["closed"] == [started["workId"]]

    assert %{"state" => "obsolete"} =
             ok(tool.("marta", "work", %{"action" => "get", "id" => started["workId"]}))
  end

  test "WF24 the case actions need the work capabilities too", %{tool: tool} do
    for {action, permission} <- [
          {"case-search", "knowledge.workflow.read"},
          {"case-start", "knowledge.workflow.read"}
        ] do
      error = refused(tool.("old", "workflow", %{"action" => action}))
      assert error["code"] == "forbidden"
      assert error["message"] =~ permission
    end
  end

  test "WF36 case-resume over MCP: resumed once, then already resumed, and pending closes with it",
       %{tool: tool} do
    started = start(tool)
    ok(close(tool, "marta", started["workId"], %{"outcome" => "rejected"}))
    id = started["caseId"]

    listed = fn who -> ok(tool.(who, "pending", %{"types" => ["case"]})) end

    assert %{"groups" => [%{"type" => "case", "items" => [item]}]} = listed.("marta")
    assert %{"id" => ^id, "urgency" => "blocks", "closesWith" => closes} = item
    assert %{"tool" => "workflow", "action" => "case-resume"} = closes
    assert closes["otherActions"] == ["case-cancel"]
    assert listed.("pedro")["totals"]["total"] == 0

    resume = fn who ->
      tool.(who, "workflow", Map.put(closes["arguments"], "requestId", unique("r")))
    end

    assert %{"code" => "forbidden"} = refused(resume.("pedro"))

    resumed = ok(resume.("marta"))
    assert %{"caseId" => ^id, "phase" => "Draft", "workId" => work} = resumed
    assert [%{"to" => "marta"}] = resumed["handoffs"]

    assert ok(resume.("marta")) == %{
             "alreadyResumed" => true,
             "caseId" => id,
             "workId" => work,
             "phase" => "Draft"
           }

    assert listed.("marta")["totals"]["total"] == 0
    assert List.last(case_get(tool, "marta", id)["history"])["kind"] == "resumed"
  end

  test "WF36 case-resume needs both capabilities, is explained and every pending type converts",
       %{tool: tool, port: port, network: network} do
    for {held, missing} <- [
          {["knowledge.work.write"], "knowledge.workflow.read"},
          {["knowledge.workflow.read"], "knowledge.work.write"}
        ] do
      token =
        member(network, unique("key"), :person, ["role:partner"], ["knowledge.claim.read" | held])

      error =
        refused(
          call(port, token, network, "workflow", %{
            "action" => "case-resume",
            "requestId" => unique("r"),
            "id" => "case_missing"
          })
        )

      assert error["code"] == "forbidden"
      assert error["message"] =~ missing
    end

    assert JSON.encode!(ok(tool.("marta", "help", %{"tool" => "workflow"}))) =~ "case-resume"

    [%{enum: types}] = TejenteWeb.Mcp.Definitions.Pending.schema().properties.types.items.anyOf
    assert "case" in types

    assert {:ok, %{types: converted}} = TejenteWeb.Mcp.ToolKit.input(%{"types" => types})
    assert :case in converted
  end

  test "PN27 WK23 an agent asks by phase for its works, and help explains it", %{tool: tool} do
    started = start(tool)

    for tool_args <- [
          {"pending", %{"phase" => "draft"}},
          {"work", %{"action" => "search", "phase" => "DRAFT"}}
        ] do
      {name, args} = tool_args
      result = ok(tool.("marta", name, args))

      case name do
        "pending" ->
          assert %{"totals" => %{"total" => 1, "byType" => %{"work" => 1}}} = result
          assert [%{"type" => "work", "items" => [%{"id" => id}]}] = result["groups"]
          assert id == started["workId"]

        "work" ->
          assert %{"total" => 1, "works" => [%{"id" => id, "phase" => "Draft"}]} = result
          assert id == started["workId"]
      end
    end

    assert %{"totals" => %{"total" => 0}} =
             ok(tool.("marta", "pending", %{"phase" => "Review", "summary" => true}))

    assert JSON.encode!(ok(tool.("marta", "help", %{"tool" => "pending"}))) =~ "phase"
  end

  test "WF29 WF30 WF31 blocking over MCP takes the route of the phase", %{tool: tool} do
    phases = [
      %{
        "name" => "Ask",
        "responsible" => %{"person" => "pedro"},
        "closes" => "c",
        "workTitle" => "Ask {case}",
        "expectedTime" => "P0D",
        "blockedHandoff" => %{"person" => "marta"},
        "next" => "Check"
      },
      %{
        "name" => "Check",
        "responsible" => %{"role" => "role:sales-lead"},
        "closes" => "c",
        "workTitle" => "Check {case}",
        "expectedTime" => "P1D",
        "onOverdue" => "reopen",
        "requiresApproval" => true,
        "blockedExit" => "Ask"
      }
    ]

    created =
      ok(
        tool.("marta", "workflow", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => "ops",
          "name" => "Checks",
          "phases" => phases
        })
      )

    ok(
      tool.("marta", "decide", %{
        "requestId" => unique("d"),
        "ids" => [created["versionId"]],
        "action" => "approve"
      })
    )

    view = ok(tool.("pedro", "workflow", %{"action" => "get", "area" => "ops"}))
    assert [%{"blockedHandoff" => %{"person" => "marta"}}, check] = view["phases"]
    assert check["onOverdue"] == "reopen"

    started =
      ok(
        tool.("marta", "workflow", %{
          "action" => "case-start",
          "requestId" => unique("s"),
          "area" => "ops",
          "name" => "Acme"
        })
      )

    block = fn who, id ->
      tool.(who, "work", %{
        "action" => "update",
        "requestId" => unique("b"),
        "id" => id,
        "state" => "blocked",
        "reason" => "No data."
      })
    end

    ok(take(tool, "pedro", started["workId"]))
    late = case_get(tool, "pedro", started["caseId"])
    assert late["delayed"]

    blocked = ok(block.("pedro", started["workId"]))
    assert [%{"to" => "marta", "status" => "sent"}] = blocked["handoffs"]
    assert case_get(tool, "pedro", started["caseId"])["waitsFor"] == %{"people" => ["marta"]}

    first = ok(close(tool, "pedro", started["workId"]))
    check_id = first["case"]["nextWorkId"]
    ok(take(tool, "lead2", check_id))
    assert %{"code" => "approval_required"} = refused(block.("lead2", check_id))

    ok(
      tool.("lead2", "work", %{
        "action" => "update",
        "requestId" => unique("o"),
        "id" => check_id,
        "state" => "open"
      })
    )

    # a key with `decide` leaves the approval phase by its exit
    ok(take(tool, "lead", check_id))
    back = ok(block.("lead", check_id))
    assert back["case"]["phase"] == "Ask"
    assert case_get(tool, "pedro", started["caseId"])["phase"] == "Ask"
  end

  # ── case-upgrade (ADR-131) ──────────────────────────────────────────────────

  defp upgrade(tool, who, args),
    do:
      tool.(
        who,
        "workflow",
        Map.merge(%{"action" => "case-upgrade", "requestId" => unique("u")}, args)
      )

  # version 2: Draft renamed to Write, for pedro; approved by the owner
  defp revise!(tool) do
    found = ok(tool.("marta", "workflow", %{"action" => "get", "area" => "offers"}))

    phases =
      Enum.map(found["phases"], fn
        %{"name" => "Draft"} = p ->
          %{p | "name" => "Write", "responsible" => %{"person" => "pedro"}}

        p ->
          p
      end)

    revised =
      ok(
        tool.("marta", "workflow", %{
          "action" => "update",
          "requestId" => unique("w"),
          "id" => found["id"],
          "phases" => phases
        })
      )

    approved =
      ok(
        tool.("marta", "decide", %{
          "requestId" => unique("d"),
          "ids" => [revised["versionId"]],
          "action" => "approve"
        })
      )

    {found["id"], approved}
  end

  defp behind(tool, case_id) do
    %{"cases" => cases} = ok(tool.("pedro", "workflow", %{"action" => "case-search"}))
    %{"workflows" => [counts]} = ok(tool.("pedro", "workflow", %{"action" => "status"}))

    {case_get(tool, "pedro", case_id)["behind"],
     Enum.find(cases, &(&1["id"] == case_id))["behind"], counts["behind"]}
  end

  test "WF66 WF67 approving says who is behind, and the marks go after the upgrade", %{
    tool: tool
  } do
    started = start(tool)
    assert behind(tool, started["caseId"]) == {nil, nil, 0}

    {workflow_id, %{"results" => [%{"effects" => [_, effect]}]}} = revise!(tool)
    assert effect =~ "1 open case follows"
    assert effect =~ "case-upgrade"
    assert behind(tool, started["caseId"]) == {true, true, 1}

    preview =
      ok(upgrade(tool, "marta", %{"workflowId" => workflow_id, "dryRun" => true}))

    assert %{"dryRun" => true, "left" => 0, "cases" => [%{"status" => "refused"} = one]} = preview
    assert one["error"]["code"] == "phase_gone"
    assert behind(tool, started["caseId"]) == {true, true, 1}

    result = ok(upgrade(tool, "marta", %{"id" => started["caseId"], "phase" => "Write"}))

    assert %{
             "status" => "upgraded",
             "from" => 1,
             "version" => 2,
             "phase" => "Write",
             "phaseFrom" => "Draft",
             "handedTo" => "pedro",
             "handoffs" => [%{"to" => "pedro", "status" => "sent"}]
           } = result

    assert behind(tool, started["caseId"]) == {nil, nil, 0}

    assert %{"status" => "already_current"} =
             ok(upgrade(tool, "marta", %{"id" => started["caseId"]}))

    assert %{"assignees" => ["pedro"], "case" => %{"phase" => "Write"}} =
             ok(tool.("pedro", "work", %{"action" => "get", "id" => started["workId"]}))

    assert List.last(case_get(tool, "marta", started["caseId"])["history"])["kind"] == "upgraded"

    refute tool.("marta", "workflow", %{"action" => "case-diagram", "id" => started["caseId"]}).error?
  end

  test "WF62 WF68 case-upgrade takes both capabilities, decides in the area and is explained", %{
    tool: tool
  } do
    started = start(tool)
    revise!(tool)

    error = refused(upgrade(tool, "old", %{"id" => started["caseId"]}))
    assert error["code"] == "forbidden"
    assert error["message"] =~ "knowledge.workflow.read"

    assert %{"code" => "forbidden"} =
             refused(upgrade(tool, "pedro", %{"id" => started["caseId"]}))

    assert %{"code" => "not_found"} = refused(upgrade(tool, "marta", %{"id" => "case_missing"}))
    assert %{"code" => "invalid_input"} = refused(upgrade(tool, "marta", %{}))

    help = JSON.encode!(ok(tool.("marta", "help", %{"tool" => "workflow"})))
    assert help =~ "case-upgrade"
    refute help =~ "can only be cancelled"
  end

  test "WF55 WF63 a whole workflow moves, and a case whose done phase is gone still reads", %{
    tool: tool
  } do
    started = start(tool)
    ok(close(tool, "marta", started["workId"]))
    found = ok(tool.("marta", "workflow", %{"action" => "get", "area" => "offers"}))
    [_draft, review | rest] = found["phases"]

    revised =
      ok(
        tool.("marta", "workflow", %{
          "action" => "update",
          "requestId" => unique("w"),
          "id" => found["id"],
          "phases" => [review | rest]
        })
      )

    ok(
      tool.("marta", "decide", %{
        "requestId" => unique("d"),
        "ids" => [revised["versionId"]],
        "action" => "approve"
      })
    )

    assert %{
             "version" => 2,
             "left" => 0,
             "cases" => [%{"status" => "upgraded", "handoffs" => []}]
           } =
             ok(upgrade(tool, "marta", %{"workflowId" => found["id"]}))

    assert %{"assignees" => ["marta"], "case" => %{"phase" => "Draft", "branches" => []}} =
             ok(tool.("marta", "work", %{"action" => "get", "id" => started["workId"]}))

    assert [%{"phase" => "Draft"}, %{"phase" => "Review"}] =
             case_get(tool, "marta", started["caseId"])["steps"]

    refute tool.("marta", "workflow", %{"action" => "case-diagram", "id" => started["caseId"]}).error?
  end
end

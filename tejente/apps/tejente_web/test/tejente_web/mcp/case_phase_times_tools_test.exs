defmodule TejenteWeb.Mcp.CasePhaseTimesToolsTest do
  # workflow phase-times as an MCP client uses it, over HTTP, in a network of simulation this test creates
  # (WF79–WF85, ADR-082).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [%{"id" => "offers", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  @keys ["knowledge.workflow.read", "knowledge.work.read"]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("times"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "reader" => member(network, "reader", :person, ["role:employee"], @keys),
      "no_work" =>
        member(network, "no_work", :person, ["role:employee"], ["knowledge.workflow.read"]),
      "no_workflow" =>
        member(network, "no_workflow", :person, ["role:employee"], ["knowledge.work.read"])
    }

    tool = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end

    created =
      ok(
        tool.("marta", "workflow", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => "offers",
          "name" => "Proposals",
          "phases" => [
            %{
              "name" => "Draft",
              "responsible" => %{"person" => "marta"},
              "closes" => "A draft",
              "workTitle" => "Draft for {case}"
            }
          ]
        })
      )

    ok(
      tool.("marta", "decide", %{
        "requestId" => unique("d"),
        "ids" => [created["versionId"]],
        "action" => "approve"
      })
    )

    {:ok, tool: tool, workflow: created["workflowId"]}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp times(tool, who, args),
    do: tool.(who, "workflow", Map.put(args, "action", "phase-times"))

  test "WF79 phase-times answers by id and by area, in the shape the client reads", %{
    tool: tool,
    workflow: id
  } do
    started =
      ok(
        tool.("marta", "workflow", %{
          "action" => "case-start",
          "requestId" => unique("s"),
          "area" => "offers",
          "name" => "Acme"
        })
      )

    for state <- ["in_progress"] do
      ok(
        tool.("marta", "work", %{
          "action" => "update",
          "requestId" => unique("u"),
          "id" => started["workId"],
          "state" => state
        })
      )
    end

    ok(
      tool.("marta", "work", %{
        "action" => "close",
        "requestId" => unique("c"),
        "id" => started["workId"],
        "outcome" => "done",
        "reason" => "Ready."
      })
    )

    body = ok(times(tool, "reader", %{"id" => id}))

    assert body["workflowId"] == id
    assert body["area"] == "offers"
    assert body["versions"] == [1]
    assert %{"done" => 1, "cancelled" => 0, "open" => 0, "stuck" => 0} = body["cases"]

    assert [%{"phase" => "Draft", "visits" => 1, "taken" => 1, "untaken" => 0} = draft] =
             body["phases"]

    assert Enum.any?(draft["notices"], &(&1 =~ "median needs 5"))
    assert {:ok, _, _} = DateTime.from_iso8601(body["period"]["since"])
    assert Enum.any?(body["notices"], &(&1 =~ "nights and weekends"))

    by_area =
      ok(
        times(tool, "reader", %{
          "area" => "offers",
          "since" => "2020-01-01T00:00:00+01:00",
          "until" => "2020-02-01T00:00:00Z",
          "version" => 1
        })
      )

    assert by_area["period"] == %{
             "since" => "2019-12-31T23:00:00Z",
             "until" => "2020-02-01T00:00:00Z"
           }

    assert by_area["version"] == 1
    assert by_area["cases"]["done"] == 0
  end

  test "WF79 a key without either permission is refused naming it", %{tool: tool, workflow: id} do
    for {who, permission} <- [
          {"no_work", "knowledge.work.read"},
          {"no_workflow", "knowledge.workflow.read"}
        ] do
      assert %{error?: true, body: body} = times(tool, who, %{"id" => id})
      assert JSON.encode!(body) =~ permission
    end
  end

  test "WF79 forged arguments are refused, never an internal error", %{tool: tool, workflow: id} do
    for args <- [
          %{},
          %{"id" => id, "area" => "offers"},
          %{"id" => 5},
          %{"area" => ["offers"]},
          %{"id" => id, "since" => 5},
          %{"id" => id, "since" => "soon"},
          %{"id" => id, "until" => "soon"},
          %{"id" => id, "until" => "9999-12-31T23:59:59-12:00"},
          %{"id" => id, "version" => "1"},
          %{"id" => id, "version" => 2},
          %{"id" => id, "version" => 100_000_000_000_000_000_000},
          %{"id" => id, "since" => "2030-01-01T00:00:00Z"}
        ] do
      assert %{error?: true, body: body} = times(tool, "marta", args), inspect(args)
      refute JSON.encode!(body) =~ "internal", inspect(args)
      refute JSON.encode!(body) =~ "has no action", inspect(args)
    end
  end

  test "WF84 an id with a NUL byte is one that is not there, never an internal error", %{
    tool: tool,
    workflow: id
  } do
    nul = id <> <<0>>

    for {args, code} <- [
          {%{"action" => "get", "id" => nul}, "not_found"},
          {%{"action" => "get", "id" => <<0>>}, "not_found"},
          {%{"action" => "get", "area" => "offers" <> <<0>>}, "area_not_found"},
          {%{"action" => "phase-times", "id" => nul}, "not_found"},
          {%{"action" => "phase-times", "area" => "offers" <> <<0>>}, "area_not_found"},
          {%{"action" => "case-get", "id" => "case_1" <> <<0>>}, "not_found"}
        ] do
      assert %{error?: true, body: %{"error" => %{"code" => ^code}}} =
               tool.("marta", "workflow", args),
             inspect(args)
    end
  end

  test "WF84 help, the description and status point to phase-times and say what it is not for", %{
    tool: tool
  } do
    help = ok(tool.("marta", "help", %{"tool" => "workflow"}))
    act = ok(tool.("marta", "help", %{"tool" => "workflow", "action" => "phase-times"}))
    status = ok(tool.("marta", "help", %{"tool" => "workflow", "action" => "status"}))

    assert JSON.encode!(help) =~ "not for judging anybody"
    assert JSON.encode!(help) =~ "the open ones have no minimum"
    assert JSON.encode!(help) =~ "the lower of the two middle times"
    assert JSON.encode!(act) =~ "since"
    assert JSON.encode!(act) =~ "status"
    assert JSON.encode!(status) =~ "phase-times"

    description = TejenteWeb.Mcp.Definitions.Workflow.description()
    assert description =~ "phase-times"
    assert description =~ "status"
  end
end

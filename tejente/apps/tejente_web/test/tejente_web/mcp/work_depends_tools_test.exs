defmodule TejenteWeb.Mcp.WorkDependsToolsTest do
  # WK30–WK35 (SPRINT-144) over MCP, in a network created by the test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [%{"id" => "producto", "owner" => "role:partner", "policy" => %{"level" => "open"}}]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("depends"), @areas)
    token = member(network, "ana", :person, ["role:partner"], member_permissions())

    work = fn action, args ->
      args = Map.merge(%{"action" => action, "requestId" => unique("r")}, args)
      args = if action in ~w(get search), do: Map.delete(args, "requestId"), else: args
      call(port, token, network, "work", args)
    end

    {:ok, work: work, ack: &call(port, token, network, "handoff", &1)}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp create(work, title, fields \\ %{}),
    do:
      ok(work.("create", Map.merge(%{"area" => "producto", "title" => title}, fields)))["workId"]

  test "WK30 WK33 dependsOn, waiting, work_waiting and startAnyway over the tool", %{work: work} do
    legal = create(work, "Textos")
    id = create(work, "Publicar", %{"dependsOn" => [legal], "assignees" => ["ana"]})

    assert %{
             "waiting" => true,
             "dependsOn" => [%{"id" => ^legal, "title" => "Textos", "state" => "open"}],
             "dependents" => []
           } = ok(work.("get", %{"id" => id}))

    assert [%{"id" => ^id}] = ok(work.("search", %{"waiting" => true}))["works"]
    assert [%{"id" => ^legal}] = ok(work.("search", %{"waiting" => false}))["works"]

    start = %{"id" => id, "state" => "in_progress"}
    assert %{error?: true, body: %{"error" => error}} = work.("update", start)
    assert error["code"] == "work_waiting"
    assert error["message"] =~ legal
    assert error["message"] =~ "startAnyway"

    assert ok(work.("update", Map.put(start, "startAnyway", true)))["changed"] == ["state"]

    assert %{"detail" => %{"anyway" => true}} =
             List.last(ok(work.("get", %{"id" => id}))["history"])
  end

  test "WK30 WK35 addDependsOn and removeDependsOn over the tool, and the handoff when free", %{
    work: work,
    ack: ack
  } do
    legal = create(work, "Textos")
    photos = create(work, "Fotos")
    id = create(work, "Publicar", %{"assignees" => ["ana"]})

    assert ok(work.("update", %{"id" => id, "addDependsOn" => [legal, photos]}))["changed"] ==
             ["depends_on"]

    ok(work.("update", %{"id" => id, "removeDependsOn" => [photos]}))
    ok(work.("close", %{"id" => legal, "outcome" => "done", "reason" => "Listo."}))

    %{"handoffs" => handoffs} = ok(ack.(%{"action" => "inbox"}))

    assert [notice] =
             Enum.filter(handoffs, &(hd(&1["messages"])["text"] =~ "Ya puedes empezar"))

    ok(ack.(%{"action" => "ack", "requestId" => unique("a"), "handoffId" => notice["handoffId"]}))

    assert %{"state" => "in_progress", "waiting" => false, "claim" => %{}} =
             ok(work.("get", %{"id" => id}))
  end
end

defmodule TejenteWeb.Mcp.WorkAcceptanceTest do
  # WK-ACCEPT (request 17): the five acceptance criteria, over HTTP, in a network created by the test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [
    %{
      "id" => "producto",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    },
    %{
      "id" => "secreto",
      "owner" => "role:boss",
      "policy" => %{"defaultVisibility" => "role:boss"}
    }
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("acc"), @areas)

    tokens = %{
      "ricardo" => member(network, "ricardo", :person, ["role:partner"]),
      "claude" => member(network, "claude", :agent, ["role:partner"]),
      "outsider" => member(network, "outsider", :person, ["role:other"])
    }

    tool = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, tool: tool}
  end

  defp create(tool, who, fields) do
    tool.(
      who,
      "work",
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("r"),
          "area" => "producto",
          "title" => "Tarea"
        },
        fields
      )
    )
  end

  test "WK-ACCEPT 1 a work is created in producto and found with work search, never as a claim in search",
       %{tool: tool} do
    %{body: %{"workId" => id}} =
      create(tool, "ricardo", %{"title" => "Implementar la familia work"})

    assert %{error?: false, body: %{"works" => [%{"id" => ^id}]}} =
             tool.("claude", "work", %{"action" => "search", "text" => "familia work"})

    assert %{error?: false, body: body} =
             tool.("claude", "search", %{"question" => "Implementar la familia work"})

    refute inspect(body) =~ id
  end

  test "WK-ACCEPT 2 assigning to Claude sends only the anchored handoff, and acknowledging starts the work",
       %{tool: tool} do
    %{body: %{"workId" => id}} = create(tool, "ricardo", %{"assignees" => ["claude"]})

    assert %{
             body: %{
               "handoffs" => [%{"handoffId" => hid, "anchor" => %{"type" => "work", "id" => ^id}}]
             }
           } =
             tool.("claude", "handoff", %{"action" => "inbox"})

    assert %{error?: false} =
             tool.("claude", "handoff", %{
               "action" => "ack",
               "requestId" => unique("a"),
               "handoffId" => hid
             })

    assert %{body: %{"state" => "in_progress"}} =
             tool.("claude", "work", %{"action" => "get", "id" => id})
  end

  test "WK-ACCEPT 3 closing with a result leaves a claim linked to the work", %{tool: tool} do
    %{body: %{"workId" => id}} = create(tool, "ricardo", %{})

    assert %{error?: false, body: %{"claimId" => claim_id}} =
             tool.("ricardo", "work", %{
               "action" => "close",
               "requestId" => unique("c"),
               "id" => id,
               "outcome" => "done",
               "reason" => "Implementado",
               "claim" => %{
                 "text" => "La familia work está implementada como una tool con action.",
                 "source" => %{
                   "location" => "docs/plans/work",
                   "excerpt" => "una tool con action"
                 }
               }
             })

    assert %{body: %{"state" => "done", "links" => [%{"type" => "claim", "id" => ^claim_id}]}} =
             tool.("ricardo", "work", %{"action" => "get", "id" => id})
  end

  test "WK-ACCEPT 4 whoever cannot see the area neither sees, finds nor receives the work", %{
    tool: tool
  } do
    %{body: %{"workId" => id}} = create(tool, "ricardo", %{})

    assert %{error?: true} = tool.("outsider", "work", %{"action" => "get", "id" => id})
    assert %{body: %{"works" => []}} = tool.("outsider", "work", %{"action" => "search"})

    assert %{body: %{"handoffs" => [%{"to" => "outsider", "status" => "failed"}]}} =
             create(tool, "ricardo", %{"assignees" => ["outsider"]})
             |> Map.update!(:body, &Map.update(&1, "handoffs", [], fn h -> h end))
  end

  test "WK-ACCEPT 5 paging never cuts silently", %{tool: tool} do
    for i <- 1..7, do: create(tool, "ricardo", %{"title" => "Trabajo #{i}"})

    seen =
      Stream.unfold({nil, 0}, fn
        :done ->
          nil

        {cursor, n} when n < 10 ->
          args = %{"action" => "search", "limit" => 3}
          args = if cursor, do: Map.put(args, "cursor", cursor), else: args
          %{body: b} = tool.("claude", "work", args)
          {b["works"], if(b["nextCursor"], do: {b["nextCursor"], n + 1}, else: :done)}
      end)
      |> Enum.flat_map(& &1)

    assert length(seen) == 7
    assert length(Enum.uniq_by(seen, & &1["id"])) == 7
  end
end

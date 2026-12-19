defmodule TejenteWeb.Mcp.WorkClaimToolsTest do
  # WK17–WK21 (SPRINT-060) over MCP: two agents of one person, in a network created by the test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, RevokeApiKey}
  alias Tejente.Knowledge.Shared.Application.Permissions

  @areas [%{"id" => "producto", "owner" => "role:partner", "policy" => %{"level" => "open"}}]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("claim"), @areas)
    user = TejenteWeb.Test.AuthHelpers.create_user(["admin"])
    add_member(network, user, "ana", ["role:partner"])

    {agent_a, token_a} = key(network, user, "agent-a")
    {_agent_b, token_b} = key(network, user, "agent-b")

    tokens = %{
      "a" => token_a,
      "b" => token_b,
      "pedro" =>
        member(
          network,
          "pedro",
          :person,
          ["role:partner"],
          Permissions.permissions() ++ ["networks.member.read"]
        )
    }

    tool = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    revoke_a = fn -> :ok = RevokeApiKey.run(%{id: agent_a, actor: user.actor}) end
    {:ok, tool: tool, revoke_a: revoke_a}
  end

  defp key(network, user, name) do
    id = Ecto.UUID.generate()

    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: id,
        name: name,
        permissions: Permissions.permissions(),
        network: network,
        actor: user.actor,
        available_for_handoffs: true
      })

    {id, token}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: body} = result
    inspect(body)
  end

  defp create(tool, fields) do
    tool.(
      "pedro",
      "work",
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("r"),
          "area" => "producto",
          "title" => "Tarea",
          "assignees" => ["ana"]
        },
        fields
      )
    )
  end

  defp start(tool, who, id),
    do:
      tool.(who, "work", %{
        "action" => "update",
        "requestId" => unique("u"),
        "id" => id,
        "state" => "in_progress"
      })

  defp close(tool, who, id),
    do:
      tool.(who, "work", %{
        "action" => "close",
        "requestId" => unique("c"),
        "id" => id,
        "outcome" => "done",
        "reason" => "Hecho"
      })

  defp pending_ids(tool, who) do
    body = ok(tool.(who, "pending", %{}))
    for group <- body["groups"], item <- group["items"], do: {item["type"], item["id"]}
  end

  defp agent_ref(tool, name) do
    %{"member" => member} = ok(tool.("pedro", "member", %{"action" => "get", "actorId" => "ana"}))
    assert Enum.sort(member["agents"]) == ["agent-a", "agent-b"]
    Enum.find(member["agentRefs"], &(&1["name"] == name))
  end

  test "WK17 WK18 a work for agent A, by the id member get answers, is only in A's pending",
       %{tool: tool} do
    %{"id" => agent_id} = agent_ref(tool, "agent-a")
    %{"workId" => id} = ok(create(tool, %{"agent" => agent_id}))

    assert pending_ids(tool, "a") == [{"work", id}]
    assert pending_ids(tool, "b") == []

    assert %{
             "assignees" => ["ana"],
             "assigneeAgents" => [
               %{"assignee" => "ana", "agent" => %{"id" => ^agent_id, "name" => "agent-a"}}
             ]
           } = ok(tool.("b", "work", %{"action" => "get", "id" => id}))

    assert refused(start(tool, "b", id)) =~ "agent-a"
    ok(start(tool, "a", id))
  end

  test "WK20 B cannot start or close what A holds, and is told who and until when", %{tool: tool} do
    %{"workId" => id} = ok(create(tool, %{"agent" => "Agent-A"}))
    ok(start(tool, "a", id))

    %{"claim" => %{"agent" => "agent-a", "expiresAt" => expires_at}} =
      ok(tool.("b", "work", %{"action" => "get", "id" => id}))

    for attempt <- [start(tool, "b", id), close(tool, "b", id)] do
      message = refused(attempt)
      assert message =~ "work_claimed"
      assert message =~ "agent-a"
      assert message =~ String.slice(expires_at, 0, 19)
    end

    ok(close(tool, "a", id))
  end

  test "WK19 WK21 with no agent, the first to start it takes it off the other's pending",
       %{tool: tool} do
    %{"workId" => id} = ok(create(tool, %{}))
    assert {"work", id} in pending_ids(tool, "a")
    assert {"work", id} in pending_ids(tool, "b")

    ok(start(tool, "b", id))

    assert pending_ids(tool, "a") == []
    assert {"work", id} in pending_ids(tool, "b")
    assert refused(start(tool, "a", id)) =~ "agent-b"
  end

  test "WK20 once agent A is revoked, the author may start the work given to it",
       %{tool: tool, revoke_a: revoke_a} do
    %{"workId" => id} = ok(create(tool, %{"agent" => "agent-a"}))
    assert refused(start(tool, "pedro", id)) =~ "work_reserved"

    revoke_a.()
    ok(start(tool, "pedro", id))
  end

  test "WK17 an agent nobody offers and an agent for two assignees are refused", %{tool: tool} do
    assert refused(create(tool, %{"agent" => "nobody"})) =~ "agent-a, agent-b"

    assert refused(create(tool, %{"assignees" => ["ana", "pedro"], "agent" => "agent-a"})) =~
             "exactly one assignee"

    assert refused(create(tool, %{"leaseMinutes" => 4})) =~ "lease"
  end
end

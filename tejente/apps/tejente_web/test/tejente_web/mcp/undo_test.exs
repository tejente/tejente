defmodule TejenteWeb.Mcp.UndoTest do
  # SPRINT-141: decide with the action undo over MCP.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @permissions ~w(
    knowledge.area.read
    knowledge.claim.read
    knowledge.claim.explore
    knowledge.claim.decide
    knowledge.claim.propose
  )

  @margins %{
    "id" => "margins",
    "owner" => "role:partner",
    "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
  }

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("undo"), areas() ++ [@margins])
    token = member(network, "marta", :person, ["role:partner"], @permissions)
    other = member(network, "pedro", :person, [], @permissions)

    %{
      call: fn name, args -> call(port, token, network, name, args) end,
      as_other: fn name, args -> call(port, other, network, name, args) end
    }
  end

  defp publish(call, area, text) do
    %{body: %{"claimId" => id}} =
      call.("propose", %{
        "requestId" => unique("req"),
        "type" => "new",
        "area" => area,
        "text" => text,
        "source" => %{"location" => "drive://x", "excerpt" => text}
      })

    id
  end

  defp decide(call, args) do
    %{error?: false, body: body} =
      call.("decide", Map.put_new_lazy(args, "requestId", fn -> unique("req") end))

    body
  end

  defp search(call) do
    %{body: body} = call.("search", %{"question" => @wool})
    Enum.map(body["results"] || [], & &1["id"])
  end

  test "DE21 decide undo brings the claim back, after saying so with dryRun", %{call: call} do
    id = publish(call, "projects", @wool)

    decide(call, %{"ids" => [id], "action" => "archive", "reason" => "Wrong one."})
    refute id in search(call)

    cmd = %{"requestId" => unique("req"), "ids" => [id], "action" => "undo"}
    assert %{"dryRun" => true, "results" => [item]} = decide(call, Map.put(cmd, "dryRun", true))
    assert %{"ok" => true, "needsReason" => true, "effects" => effects} = item
    assert effects == ["#{id} restored (active)"]
    refute id in search(call)

    cmd = Map.put(cmd, "reason", "It was the other one.")
    assert %{"results" => [%{"ok" => true, "effects" => ^effects}]} = first = decide(call, cmd)
    assert id in search(call)
    # the same requestId answers the same, without undoing twice
    assert decide(call, cmd) == first

    %{body: %{"entries" => entries}} = call.("history", %{"id" => id})
    assert List.last(entries)["summary"] == "archive undone: It was the other one."
  end

  test "DE28 a claim that is not seen is not_found, like one that is not there", %{
    call: call,
    as_other: as_other
  } do
    hidden = publish(call, "margins", "The partner margin is twelve per cent.")
    decide(call, %{"ids" => [hidden], "action" => "archive", "reason" => "Old."})

    answer = fn id ->
      %{"results" => [item]} =
        decide(as_other, %{"ids" => [id], "action" => "undo", "reason" => "Mine."})

      %{item | "id" => "x", "error" => %{item["error"] | "message" => ""}}
    end

    assert answer.(hidden) == answer.("claim_" <> Ecto.UUID.generate())
    assert answer.(hidden)["error"]["code"] == "not_found"
  end

  test "DE21 the schema takes undo and help explains it", %{call: call} do
    %{body: body} = call.("help", %{"tool" => "decide"})
    text = JSON.encode!(body)
    assert text =~ "undo"
    assert text =~ "7 days"
  end
end

defmodule TejenteWeb.Mcp.CatchUpToolsTest do
  # SPRINT-146: the tool catch_up as a real MCP client sees it, over HTTP.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "bids",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("cu"), @areas)
    user = TejenteWeb.Test.AuthHelpers.create_user()
    :ok = add_member(network, user, "marta", ["role:partner"])

    # two keys of one person: each is its own agent
    key = fn ->
      Plug.Test.conn(:get, "/")
      |> TejenteWeb.Test.AuthHelpers.with_api_key_of(user, member_permissions(), network)
      |> token()
    end

    pedro = member(network, "pedro")
    call = fn token, name, args -> call(port, token, network, name, args) end
    %{call: call, marta: key.(), other: key.(), pedro: pedro, network: network}
  end

  defp publish(call, token, area, text) do
    body = %{
      "requestId" => unique("p"),
      "type" => "new",
      "area" => area,
      "text" => text,
      "source" => %{"location" => "drive://a", "excerpt" => text}
    }

    %{error?: false, body: %{"claimId" => id}} = call.(token, "propose", body)
    id
  end

  defp ago(seconds),
    do:
      DateTime.utc_now()
      |> DateTime.add(-seconds)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

  test "CH1 a new claim is told in the summary and in the detail, with nextSince", ctx do
    %{call: call, marta: marta, pedro: pedro} = ctx
    id = publish(call, marta, "projects", "Stairs have two handrails.")

    assert %{error?: false, body: body} = call.(pedro, "catch_up", %{})
    assert %{"total" => 1, "more" => 0, "nextSince" => next, "period" => _} = body
    assert [%{"id" => ^id, "change" => "new", "area" => "projects"} = item] = body["top"]
    assert item["text"] == "Stairs have two handrails."
    assert [%{"area" => "projects", "total" => 1, "changes" => %{"new" => 1}}] = body["areas"]

    assert %{body: %{"changes" => [%{"id" => ^id}], "note" => note}} =
             call.(pedro, "catch_up", %{"area" => "projects", "since" => next})

    assert note =~ "nextSince"
  end

  test "CH7 the key that wrote it is not told; another key of the same person is", ctx do
    %{call: call, marta: marta, other: other} = ctx
    id = publish(call, marta, "projects", "Walls are 30 cm thick.")

    assert %{body: %{"noChanges" => true, "nextSince" => _}} = call.(marta, "catch_up", %{})
    assert %{body: %{"top" => [%{"id" => ^id}]}} = call.(other, "catch_up", %{})
  end

  test "CH13 dates: an offset is read, none is refused, and so is what is not a date", ctx do
    %{call: call, marta: marta, pedro: pedro} = ctx
    publish(call, marta, "projects", "Walls are 30 cm thick.")

    offset =
      DateTime.utc_now()
      |> DateTime.add(2 * 3600 - 3600)
      |> DateTime.to_naive()
      |> NaiveDateTime.truncate(:second)
      |> NaiveDateTime.to_iso8601()

    assert %{error?: false, body: %{"total" => 1}} =
             call.(pedro, "catch_up", %{"since" => offset <> "+02:00"})

    for bad <- [
          offset,
          "2026-12-01",
          "yesterday",
          "",
          "+10000-01-01T00:00:00Z",
          "-9999-01-01T00:00:00Z",
          "9999-12-31T23:59:59Z",
          "2026-12-01T00:00:00Z\u0000",
          ago(91 * 86_400),
          ago(-60)
        ] do
      assert %{error?: true, body: %{"error" => %{"code" => "invalid_input"}}} =
               call.(pedro, "catch_up", %{"since" => bad}),
             inspect(bad)
    end

    assert %{error?: false} = call.(pedro, "catch_up", %{"since" => ago(89 * 86_400)})
  end

  test "CH13 an area that is not seen answers as one that does not exist", ctx do
    %{call: call, pedro: pedro} = ctx

    ask = fn area -> call.(pedro, "catch_up", %{"area" => area}).body["error"] end

    assert %{"code" => "area_not_found", "message" => hidden} = ask.("bids")
    assert %{"code" => "area_not_found", "message" => missing} = ask.("nowhere")
    assert String.replace(hidden, "bids", "nowhere") == missing
  end

  test "CH15 pages come with the cursor of the last one", ctx do
    %{call: call, marta: marta, pedro: pedro} = ctx
    for n <- 1..3, do: publish(call, marta, "projects", "Rule number #{n} of the stairs.")

    args = %{"area" => "projects", "limit" => 2}

    assert %{body: %{"changes" => [a, b], "nextCursor" => cursor}} =
             call.(pedro, "catch_up", args)

    assert %{body: %{"changes" => [c]} = last} =
             call.(pedro, "catch_up", Map.put(args, "cursor", cursor))

    refute Map.has_key?(last, "nextCursor")
    assert Enum.uniq([a["id"], b["id"], c["id"]]) == [a["id"], b["id"], c["id"]]

    assert %{body: %{"error" => %{"code" => "invalid_cursor"}}} =
             call.(pedro, "catch_up", Map.put(args, "cursor", "forged"))
  end

  test "CH18 the description says that a change may come twice, and the cursor carries since",
       ctx do
    %{pedro: pedro, network: network, port: port} = ctx
    tools = rpc(port, pedro, network, "tools/list").message["result"]["tools"]
    tool = Enum.find(tools, &(&1["name"] == "catch_up"))

    assert tool["description"] =~ "may come twice"
    assert tool["inputSchema"]["properties"]["cursor"]["description"] =~ "since"
  end

  test "CH16 a key without permission to read claims is refused naming it", ctx do
    %{call: call, network: network} = ctx
    limited = member(network, "limited", :person, [], ["knowledge.document.read"])

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
             call.(limited, "catch_up", %{})

    assert message =~ "knowledge.claim.read"
  end

  test "CH16 the tool only reads, and help and the neighbour tools lead to it", ctx do
    %{call: call, pedro: pedro, network: network, port: port} = ctx

    tools = rpc(port, pedro, network, "tools/list").message["result"]["tools"]
    tool = Enum.find(tools, &(&1["name"] == "catch_up"))
    assert tool["annotations"]["readOnlyHint"]
    assert tool["inputSchema"]["additionalProperties"] == false

    for name <- ~w(history pending) do
      assert Enum.find(tools, &(&1["name"] == name))["description"] =~ "catch_up"
      assert "catch_up" in call.(pedro, "help", %{"tool" => name}).body["seeAlso"]
    end

    assert %{body: %{"error" => %{"message" => hint}}} =
             call.(pedro, "catch_up", %{"from" => ago(60)})

    assert hint =~ "since"
  end
end

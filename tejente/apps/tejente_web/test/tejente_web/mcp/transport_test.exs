defmodule TejenteWeb.Mcp.TransportTest do
  # MC1/MC3 and TN (`t-mcp-mismatch`) on Phantom's 2026-07-28 transport.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.McpHelpers

  setup_all do: start_server()

  setup %{conn: conn, port: port} do
    acme = create_network(unique("acme"))
    user = create_user()
    add_member(acme, user, "luis", ["role:technical-architect"])
    token = conn |> with_api_key_of(user, ["knowledge.claim.read"], acme) |> token()
    {:ok, acme: acme, token: token, port: port}
  end

  test "MC1 lists the tools of the network and answers as the actor of the key", %{
    port: port,
    token: t,
    acme: acme
  } do
    assert %{status: 200, message: %{"result" => %{"tools" => tools}}} =
             rpc(port, t, acme, "tools/list")

    assert "whoami" in Enum.map(tools, & &1["name"])

    call = %{"name" => "whoami", "arguments" => %{}}

    assert %{message: %{"result" => %{"structuredContent" => who}}} =
             rpc(port, t, acme, "tools/call", call, %{"mcp-name" => "whoami"})

    assert %{"network" => ^acme, "actor" => %{"id" => "luis"}} = who
  end

  test "MC1 server/discover announces 2026-07-28 and the per-request protocol", %{
    port: port,
    token: t,
    acme: acme
  } do
    assert %{
             message: %{
               "result" => %{
                 "supportedVersions" => ["2026-07-28"],
                 "resultType" => "complete",
                 "cacheScope" => "private"
               }
             }
           } =
             rpc(port, t, acme, "server/discover")
  end

  test "MC1 a client of the 2025-06-18 revision still negotiates with initialize", %{
    port: port,
    token: t,
    acme: acme
  } do
    body =
      JSON.encode!(%{
        jsonrpc: "2.0",
        id: 1,
        method: "initialize",
        params: %{
          protocolVersion: "2025-06-18",
          capabilities: %{},
          clientInfo: %{name: "t", version: "1"}
        }
      })

    headers = %{
      "authorization" => "Bearer " <> t,
      "accept" => "application/json, text/event-stream"
    }

    assert %{message: %{"result" => %{"protocolVersion" => "2025-06-18"}}} =
             post_raw(port, acme, body, headers)
  end

  test "SS28 initialize answers the instructions, with the criterion to look for before acting",
       %{
         port: port,
         token: t,
         acme: acme
       } do
    body =
      JSON.encode!(%{
        jsonrpc: "2.0",
        id: 1,
        method: "initialize",
        params: %{
          protocolVersion: "2025-06-18",
          capabilities: %{},
          clientInfo: %{name: "t", version: "1"}
        }
      })

    headers = %{
      "authorization" => "Bearer " <> t,
      "accept" => "application/json, text/event-stream"
    }

    assert %{message: %{"result" => %{"instructions" => instructions}}} =
             post_raw(port, acme, body, headers)

    assert instructions =~ "Tools of Tejente. Call whoami"

    assert String.ends_with?(
             instructions,
             "following each pointer's `instruction`. " <>
               "Before acting for the company (sending, committing, spending, publishing, deleting), " <>
               "search for its criterion, and for what hangs on whom it affects (entity), even if " <>
               "nobody asks you to, and read every result. If it is forbidden, do not execute " <>
               "it. If it needs somebody else's approval, prepare the action and do not execute it " <>
               "without their own yes. " <>
               "If there is no criterion, use report_gap, and ask your person before anything that " <>
               "cannot be undone unless they already ordered that very action."
           )
  end

  test "MC3 refuses a foreign Origin, a header that disagrees with the body and GET", %{
    port: port,
    token: t,
    acme: acme
  } do
    assert %{status: 403} =
             rpc(port, t, acme, "tools/list", %{}, %{"origin" => "https://evil.example"})

    assert %{status: 400} = rpc(port, t, acme, "tools/list", %{}, %{"mcp-method" => "tools/call"})
    assert get_raw(port, t, acme) == 405
  end

  test "MC32 GET is 405 with any protocol version, after the same authentication as a POST", %{
    port: port,
    token: t,
    acme: acme
  } do
    for version <- ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25", "2026-07-28"] do
      assert get_raw(port, t, acme, %{"mcp-protocol-version" => version}) == 405
    end

    legacy = %{"mcp-protocol-version" => "2025-06-18"}
    globex = create_network(unique("globex"))

    assert get_raw(port, nil, acme, legacy) == 401
    assert get_raw(port, "ak_nonsense", acme, legacy) == 401
    assert get_raw(port, t, globex, legacy) == 403
    assert get_raw(port, t, acme, %{"origin" => "https://evil.example"}) == 403
    assert get_raw(port, t, acme, %{"host" => "evil.example"}) == 403
  end

  test "MC3 a body that is not JSON is a JSON-RPC parse error", %{
    port: port,
    token: t,
    acme: acme
  } do
    headers = %{
      "authorization" => "Bearer " <> t,
      "content-type" => "application/json",
      "accept" => "application/json"
    }

    assert %{status: 400, message: %{"error" => %{"code" => -32_700}}} =
             post_raw(port, acme, "{not json", headers)
  end

  test "MC1 no key is 401 with a challenge", %{port: port, acme: acme} do
    assert %{status: 401, headers: headers} = rpc(port, nil, acme, "tools/list")
    assert Enum.any?(headers, fn {k, v} -> k == "www-authenticate" and v =~ "Bearer" end)
  end

  test "MC1 an API key of acme on /n/globex/mcp is rejected", %{port: port, token: t, acme: acme} do
    globex = create_network(unique("globex"))

    assert %{status: 403} = rpc(port, t, globex, "tools/list")
    assert %{status: 200} = rpc(port, t, acme, "tools/list")
  end

  test "AU7 a key scoped to acme is rejected on globex even if its owner is a member", %{
    port: port,
    acme: acme
  } do
    globex = create_network(unique("globex"))
    user = create_user()
    add_member(acme, user, "ana", ["role:technical-architect"])
    add_member(globex, user, "ana", ["role:technical-architect"])

    token =
      Plug.Test.conn(:get, "/")
      |> with_api_key_of(
        user,
        member_permissions(),
        acme
      )
      |> token()

    assert %{status: 403} = rpc(port, token, globex, "tools/list")
    assert %{status: 200} = rpc(port, token, acme, "tools/list")
  end

  test "MC1 a deleted network is not served", %{port: port, token: t, acme: acme} do
    {:ok, _} =
      Tejente.Networks.Networks.Application.DeleteNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: acme
      })

    assert %{status: 403} = rpc(port, t, acme, "tools/list")
  end
end

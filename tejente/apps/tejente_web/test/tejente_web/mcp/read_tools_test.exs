defmodule TejenteWeb.Mcp.ReadToolsTest do
  # The tools as a real MCP client sees them, over HTTP (MC1/MC2/MC3).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @secret "Benimaclet bid ceiling is 1.2 million euros."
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
    network = create_network(unique("r"), @areas)
    marta = member(network, "marta", :person, ["role:partner", "role:auditor"])
    pedro = member(network, "pedro")
    limited = member(network, "limited", :person, [], ["knowledge.document.read"])
    reader = member(network, "reader", :person, [], ["knowledge.claim.read"])
    call = fn token, name, args -> call(port, token, network, name, args) end

    publish = fn area, text ->
      body = %{
        "requestId" => "p-" <> text,
        "type" => "new",
        "area" => area,
        "text" => text,
        "source" => %{"location" => "drive://a", "excerpt" => text}
      }

      call.(marta, "propose", body).body["claimId"]
    end

    wool = publish.("projects", @wool)
    secret = publish.("bids", @secret)

    call.(marta, "link", %{
      "requestId" => "link-1-aaaa",
      "from" => "project:benimaclet",
      "to" => wool,
      "type" => "applies"
    })

    {:ok,
     call: call,
     marta: marta,
     pedro: pedro,
     limited: limited,
     reader: reader,
     wool: wool,
     secret: secret,
     network: network}
  end

  test "MC1 lists the tools", %{port: port, pedro: pedro, network: network} do
    %{message: %{"result" => %{"tools" => tools}}} = rpc(port, pedro, network, "tools/list")

    assert tools |> Enum.map(& &1["name"]) |> Enum.reject(&(&1 == "whoami")) |> Enum.sort() ==
             ~w(access admin_log agent_key catch_up custody decide dispute entity expect_questions explore form get_claim handoff help history ingest link list_areas list_claims list_imports list_subscriptions listen manage_areas member move_claim neighbours onboarding paths pending pointer propose report_gap search secret skill subscribe trace update_gap who_knows work workflow)

    assert Enum.all?(tools, &(&1["inputSchema"]["additionalProperties"] == false))

    # Art. ADR-040: the tool tells the agent what to do with live data.
    search = Enum.find(tools, &(&1["name"] == "search"))
    assert search["description"] =~ "`pointer`"
    assert search["description"] =~ "instruction"
    assert search["description"] =~ "do not know"
    assert search["description"] =~ "report_gap"
    search = Enum.find(tools, &(&1["name"] == "search"))
    assert %{"readOnlyHint" => true, "openWorldHint" => false} = search["annotations"]
  end

  test "AU2 a key without a knowledge capability is refused and can still say who it is", %{
    call: call,
    limited: limited
  } do
    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.(limited, "search", %{"question" => @wool})

    assert %{error?: false, body: %{"network" => _}} = call.(limited, "whoami", %{})
  end

  test "AU4 history with includeQueries needs the audit capability", %{
    call: call,
    reader: reader,
    marta: marta,
    wool: wool
  } do
    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.(reader, "history", %{"id" => wool, "includeQueries" => true})

    assert %{error?: false} = call.(marta, "history", %{"id" => wool, "includeQueries" => true})
  end

  test "MC1 answers each tool as the actor of the token", %{
    call: call,
    marta: marta,
    pedro: pedro,
    wool: wool
  } do
    assert %{
             body: %{"answered" => true, "results" => [%{"id" => ^wool, "state" => "active"} | _]}
           } =
             call.(pedro, "search", %{"question" => @wool})

    assert call.(pedro, "list_areas", %{}).body["areas"] |> Enum.map(& &1["id"]) == ["projects"]
    assert call.(marta, "list_areas", %{}).body["areas"] |> length() == 2

    assert %{"nodes" => [%{"id" => "project:benimaclet"} | _]} =
             call.(pedro, "trace", %{"id" => wool}).body

    history = call.(pedro, "history", %{"id" => wool, "at" => "2027-01-01T00:00:00Z"}).body
    assert %{"claim" => %{"id" => ^wool, "text" => @wool}} = history
  end

  test "LC1 list_claims enumerates what the actor can see, filtered and paged", %{
    call: call,
    marta: marta,
    pedro: pedro,
    reader: reader,
    wool: wool,
    secret: secret
  } do
    assert %{error?: false, body: %{"claims" => [%{"id" => ^wool}], "total" => 1}} =
             call.(pedro, "list_claims", %{})

    assert %{body: %{"claims" => [%{"id" => ^wool, "validFrom" => at}], "nextCursor" => ^wool}} =
             call.(marta, "list_claims", %{"limit" => 1})

    assert %{body: %{"claims" => [%{"id" => ^secret}], "nextCursor" => nil}} =
             call.(marta, "list_claims", %{"limit" => 1, "cursor" => wool})

    # Only the capability to read, and no role: the open area, not the partners' one.
    assert %{body: %{"total" => 1}} =
             call.(reader, "list_claims", %{"states" => ["active", "archived"], "from" => at})

    assert %{body: %{"claims" => [%{"id" => ^secret}], "total" => 1}} =
             call.(marta, "list_claims", %{"keywords" => ["benimaclet", "CEILING"]})

    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
             call.(pedro, "list_claims", %{"area" => "bids"})
  end

  test "LS1 list_subscriptions recovers what the caller follows", %{
    call: call,
    marta: marta,
    pedro: pedro,
    reader: reader,
    wool: wool
  } do
    args = %{
      "requestId" => "ls-sub-1-aaaa",
      "target" => %{"claim" => wool},
      "events" => ["change"]
    }

    %{body: %{"subscriptionId" => id, "until" => until}} = call.(marta, "subscribe", args)

    assert call.(marta, "list_subscriptions", %{}).body == %{
             "subscriptions" => [
               %{
                 "id" => id,
                 "target" => %{"claim" => wool},
                 "events" => ["change"],
                 "until" => until
               }
             ]
           }

    assert call.(pedro, "list_subscriptions", %{}).body == %{"subscriptions" => []}

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.(reader, "list_subscriptions", %{})
  end

  test "DU1 a propose dry run names the claim that already says it", %{
    call: call,
    marta: marta,
    wool: wool
  } do
    args = %{
      "requestId" => "du-dry-1-aaaa",
      "type" => "new",
      "area" => "projects",
      "text" => @wool,
      "source" => %{"location" => "drive://b"},
      "dryRun" => true
    }

    assert %{
             "status" => "dry_run_ok",
             "possibleDuplicate" => %{"id" => ^wool},
             "similar" => [%{"id" => ^wool, "text" => @wool, "state" => "active"} | _]
           } = call.(marta, "propose", args).body
  end

  test "MC1 never returns what the actor cannot see", %{
    call: call,
    marta: marta,
    pedro: pedro,
    secret: secret
  } do
    found = call.(pedro, "search", %{"question" => @secret})
    refute JSON.encode!(found.body) =~ "1.2 million"

    assert %{"error" => %{"code" => "not_found"}} =
             call.(pedro, "history", %{"id" => secret}).body

    assert %{"results" => [%{"id" => ^secret} | _]} =
             call.(marta, "search", %{"question" => @secret}).body
  end

  test "MC1 gives the query log only to auditors, without vectors", %{
    call: call,
    marta: marta,
    pedro: pedro
  } do
    args = %{"area" => "projects", "includeQueries" => true}
    assert %{"error" => %{"code" => "forbidden"}} = call.(pedro, "history", args).body

    log = call.(marta, "history", args)
    refute log.error?
    refute JSON.encode!(log.body) =~ ~s("vector)
  end

  test "MC2 rejects input that does not match the schema, including an actor", %{
    call: call,
    pedro: pedro,
    wool: wool
  } do
    for args <- [%{"question" => ""}, %{"question" => "x", "actor" => "marta"}] do
      assert call.(pedro, "search", args).error?
    end

    assert call.(pedro, "history", %{"id" => wool, "at" => "yesterday"}).error?
  end

  test "MC1 requires a known token", %{port: port, network: network} do
    assert %{status: 401} = rpc(port, nil, network, "tools/list")

    assert %{status: 401} =
             rpc(port, "ak_nope_" <> String.duplicate("x", 40), network, "tools/list")
  end

  test "MC3 refuses foreign hosts and origins, other paths, bad and huge bodies", %{
    port: port,
    pedro: pedro,
    network: network
  } do
    assert %{status: 403} =
             rpc(port, pedro, network, "tools/list", %{}, %{"host" => "evil.example"})

    assert %{status: 403} =
             rpc(port, pedro, network, "tools/list", %{}, %{"origin" => "https://evil.example"})

    {:ok, {{_, other, _}, _, _}} =
      :httpc.request(
        :post,
        {~c"http://127.0.0.1:#{port}/other", [], ~c"application/json", "{}"},
        [],
        []
      )

    assert other == 404

    auth = %{
      "authorization" => "Bearer " <> pedro,
      "content-type" => "application/json",
      "accept" => "application/json"
    }

    assert %{status: 400} = post_raw(port, network, "{", auth)

    assert %{status: 413} =
             post_raw(port, network, JSON.encode!(String.duplicate("x", 16_000_000)), auth)
  end

  test "SE8 a pointer result carries the instruction to read its locator", %{
    call: call,
    marta: marta,
    pedro: pedro,
    network: network
  } do
    %{body: %{"claimId" => id}} =
      call.(marta, "propose", %{
        "requestId" => "pointer-1-aaaa",
        "type" => "new",
        "area" => "projects",
        "text" => "El precio del item 42 está en el ERP.",
        "source" => %{"location" => "sap://prices/item-42", "excerpt" => "Item 42 price"}
      })

    # propose no longer creates pointer claims (PT26): an old one, as the ones already in the network
    old_pointer(network, id, %{system: "sap", locator: "prices/item-42"})

    %{body: %{"results" => results}} =
      call.(pedro, "search", %{"question" => "precio del item 42"})

    hit = Enum.find(results, &(&1["id"] == id))

    assert hit["type"] == "pointer"
    assert hit["instruction"] =~ "Live data: do not answer with this text."
    assert hit["instruction"] =~ "Read prices/item-42 in sap"
  end

  defp old_pointer(network, id, pointer) do
    {:ok, config, _status} = TejenteWeb.Composition.load_config(network)
    d = TejenteWeb.Composition.deps(network, config)

    d.uow.in_area(d.scope, "projects", fn tx ->
      :ok = d.claims.save(tx, %{d.claims.get(tx, id) | type: :pointer, pointer: pointer})
    end)
  end

  test "SE9 a question the network does not know says so over MCP", %{call: call, pedro: pedro} do
    %{body: body} =
      call.(pedro, "search", %{"question" => "¿Cuántos días de vacaciones hay en la empresa?"})

    assert body["answered"] == false
    assert body["outcome"] == "none"
    assert body["guidance"] =~ "The network does not know this."
    assert body["guidance"] =~ "report_gap"
  end
end

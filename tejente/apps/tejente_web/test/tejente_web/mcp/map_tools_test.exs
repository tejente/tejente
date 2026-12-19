defmodule TejenteWeb.Mcp.MapToolsTest do
  # The map for agents (D7): the reads of the Mapa screens as MCP tools, over HTTP.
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
  @secret "Benimaclet bid ceiling is 1.2 million euros."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("m"), @areas)
    marta = member(network, "marta", :person, ["role:partner"])
    pedro = member(network, "pedro")
    blind = member(network, "blind", :person, [], ["knowledge.area.read"])
    call = fn token, name, args -> call(port, token, network, name, args) end

    publish = fn area, text, extra ->
      body = %{
        "requestId" => "p-" <> text,
        "type" => "new",
        "area" => area,
        "text" => text,
        "source" => %{"location" => "drive://a", "excerpt" => text}
      }

      call.(marta, "propose", Map.merge(body, extra)).body["claimId"]
    end

    link = fn from, to ->
      %{error?: false} =
        call.(marta, "link", %{
          "requestId" => "link-#{System.unique_integer([:positive])}",
          "from" => from,
          "to" => to,
          "type" => "depends_on"
        })
    end

    base =
      publish.("projects", "Facades are insulated to the standard of zone B.", %{
        "validUntil" => "2030-01-01T00:00:00Z"
      })

    centre = publish.("projects", "Ventilated facades use 8 cm of mineral wool.", %{})

    users =
      for n <- 1..4,
          do: publish.("projects", "Building #{n} follows the facade detail.", %{})

    secret = publish.("bids", @secret, %{})

    # hidden by its audience in an area pedro reads: counted. `secret`, in an area he does not: not even
    restricted =
      publish.("projects", "Retainage is five percent.", %{"visibility" => "role:partner"})

    link.(centre, base)
    Enum.each(users ++ [secret, restricted], &link.(&1, centre))

    {:ok,
     call: call,
     marta: marta,
     pedro: pedro,
     blind: blind,
     network: network,
     link: link,
     base: base,
     centre: centre,
     users: users,
     secret: secret,
     restricted: restricted}
  end

  defp error(%{error?: true, body: %{"error" => %{"code" => code, "message" => message}}}),
    do: {code, message}

  defp tools(port, token, network) do
    %{message: %{"result" => %{"tools" => tools}}} = rpc(port, token, network, "tools/list")
    Map.new(tools, &{&1["name"], &1})
  end

  test "MC8 neighbours gives the claim, what it relies on and what relies on it", ctx do
    %{error?: false, body: body} = ctx.call.(ctx.pedro, "neighbours", %{"id" => ctx.centre})

    assert %{"id" => id, "state" => "active", "area" => "projects"} = body["centre"]
    assert id == ctx.centre

    base = ctx.base

    assert %{
             "shown" => [%{"id" => ^base, "link" => "depends_on", "state" => "active"}],
             "total" => 1,
             "byArea" => [],
             "hidden" => 0
           } = body["up"]

    assert %{"shown" => shown, "total" => 5, "hidden" => 1} = body["down"]
    assert length(shown) == 3
    assert Enum.all?(shown, &(&1["id"] in ctx.users and &1["link"] == "depends_on"))
    assert body["down"]["byArea"] == [%{"area" => "projects", "count" => 1}]
  end

  test "MC8 neighbours never names a claim or an area the caller cannot see", ctx do
    hidden = ctx.call.(ctx.pedro, "neighbours", %{"id" => ctx.centre})
    json = JSON.encode!(hidden.body)

    refute json =~ ctx.secret
    refute json =~ "1.2 million"
    refute json =~ "bids"

    seen = ctx.call.(ctx.marta, "neighbours", %{"id" => ctx.centre}).body["down"]
    assert %{"total" => 6, "hidden" => 0} = seen
  end

  test "MC8 neighbours takes a lower limit and teaches its range", ctx do
    body = ctx.call.(ctx.pedro, "neighbours", %{"id" => ctx.centre, "limit" => 1}).body
    assert %{"shown" => [_], "total" => 5} = body["down"]
    assert body["down"]["byArea"] == [%{"area" => "projects", "count" => 3}]

    for limit <- [0, 4] do
      assert {"invalid_input", message} =
               error(ctx.call.(ctx.pedro, "neighbours", %{"id" => ctx.centre, "limit" => limit}))

      assert message =~ "limit must be between 1 and 3"
    end
  end

  test "MC8 neighbours answers a hidden claim as one that does not exist", ctx do
    assert {"not_found", hidden} =
             error(ctx.call.(ctx.pedro, "neighbours", %{"id" => ctx.secret}))

    assert {"not_found", unknown} =
             error(ctx.call.(ctx.pedro, "neighbours", %{"id" => "claim_nope"}))

    assert String.replace(hidden, ctx.secret, "x") == String.replace(unknown, "claim_nope", "x")
    assert unknown =~ "search"
    refute hidden =~ "bids"
  end

  test "MC8 neighbours says how to send the claim", ctx do
    assert {"invalid_input", missing} = error(ctx.call.(ctx.pedro, "neighbours", %{}))
    assert missing =~ "neighbours needs id"

    assert {"invalid_input", wrong} =
             error(ctx.call.(ctx.pedro, "neighbours", %{"claimId" => ctx.centre}))

    assert wrong =~ "the claim goes in id"
  end

  test "MC8 neighbours says when to use it", %{port: port, pedro: pedro, network: network} do
    tool = tools(port, pedro, network)["neighbours"]

    assert tool["description"] =~ "trace"
    assert tool["description"] =~ "explore"
    assert %{"readOnlyHint" => true, "openWorldHint" => false} = tool["annotations"]
  end

  test "MC9 a key that cannot read claims sees neither neighbours nor paths", ctx do
    listed = tools(ctx.port, ctx.blind, ctx.network)

    refute Map.has_key?(listed, "neighbours")
    refute Map.has_key?(listed, "paths")
    assert Map.has_key?(listed, "whoami")
    assert Map.has_key?(listed, "get_claim")

    for {name, args} <- [
          {"neighbours", %{"id" => ctx.centre}},
          {"paths", %{"from" => ctx.centre, "to" => ctx.base}}
        ] do
      refused = ctx.call.(ctx.blind, name, args)
      assert refused.error?
      refute JSON.encode!(refused.body) =~ "mineral wool"
    end
  end

  test "MC10 paths gives each path step by step, with what expires first", ctx do
    [from | _] = ctx.users
    %{centre: centre, base: base} = ctx

    %{error?: false, body: body} =
      ctx.call.(ctx.pedro, "paths", %{"from" => from, "to" => base})

    assert %{"paths" => [path], "hiddenPaths" => 0, "moreHidden" => false} = body
    assert %{"hops" => 2, "doubtful" => 0, "weakest" => ^base, "areas" => ["projects"]} = path

    assert [
             %{"id" => ^from, "link" => "depends_on", "area" => "projects"},
             %{"id" => ^centre, "link" => "depends_on", "owner" => "role:partner"},
             %{"id" => ^base, "link" => nil, "validUntil" => "2030-01-01" <> _}
           ] = path["steps"]
  end

  test "MC10 paths says which paths pass through suspect claims", ctx do
    [from | _] = ctx.users

    %{error?: false} =
      ctx.call.(ctx.marta, "dispute", %{
        "requestId" => "dispute-1-aaaa",
        "id" => ctx.base,
        "type" => "doubtful",
        "reason" => "The standard changed."
      })

    %{body: %{"paths" => [path]}} =
      ctx.call.(ctx.pedro, "paths", %{"from" => from, "to" => ctx.base})

    assert path["doubtful"] == Enum.count(path["steps"], &(&1["state"] == "suspect"))
    assert path["doubtful"] > 0
  end

  test "MC10 paths counts the paths through hidden claims and never names them", ctx do
    [from | _] = ctx.users
    ctx.link.(from, ctx.secret)
    ctx.link.(from, ctx.restricted)

    body = ctx.call.(ctx.pedro, "paths", %{"from" => from, "to" => ctx.base}).body
    assert %{"paths" => [_], "hiddenPaths" => 1} = body
    json = JSON.encode!(body)
    refute json =~ ctx.secret
    refute json =~ ctx.restricted
    refute json =~ "1.2 million"
    refute json =~ "bids"

    assert %{"paths" => [_, _, _], "hiddenPaths" => 0} =
             ctx.call.(ctx.marta, "paths", %{"from" => from, "to" => ctx.base}).body
  end

  test "MC10 paths looks no further than the depth asked for", ctx do
    [from | _] = ctx.users
    args = %{"from" => from, "to" => ctx.base}

    assert %{"paths" => []} = ctx.call.(ctx.pedro, "paths", Map.put(args, "depth", 1)).body
    assert %{"paths" => [_]} = ctx.call.(ctx.pedro, "paths", Map.put(args, "depth", 2)).body

    for depth <- [0, 11] do
      assert {"invalid_input", message} =
               error(ctx.call.(ctx.pedro, "paths", Map.put(args, "depth", depth)))

      assert message =~ "depth must be between 1 and 10"
    end
  end

  test "MC10 paths refuses the same claim at both ends and says what to use", ctx do
    assert {"invalid_input", message} =
             error(ctx.call.(ctx.pedro, "paths", %{"from" => ctx.base, "to" => ctx.base}))

    assert message =~ "from and to must differ"
    assert message =~ "neighbours"
  end

  test "MC10 paths answers a hidden claim at either end as one that does not exist", ctx do
    for end_ <- ["from", "to"] do
      args = &Map.put(%{"from" => ctx.centre, "to" => ctx.base}, end_, &1)

      assert {"not_found", hidden} = error(ctx.call.(ctx.pedro, "paths", args.(ctx.secret)))
      assert {"not_found", unknown} = error(ctx.call.(ctx.pedro, "paths", args.("claim_nope")))

      assert String.replace(hidden, ctx.secret, "x") ==
               String.replace(unknown, "claim_nope", "x")

      assert unknown =~ "search"
    end
  end

  test "MC10 paths says how to send its ends", ctx do
    assert {"invalid_input", missing} = error(ctx.call.(ctx.pedro, "paths", %{}))
    assert missing =~ "paths needs from"
    assert missing =~ "paths needs to"

    assert {"invalid_input", wrong} =
             error(
               ctx.call.(ctx.pedro, "paths", %{
                 "from" => ctx.centre,
                 "to" => ctx.base,
                 "maxDepth" => 3
               })
             )

    assert wrong =~ "goes in depth"
  end

  test "MC10 paths says when to use it", %{port: port, pedro: pedro, network: network} do
    listed = tools(port, pedro, network)
    tool = listed["paths"]

    for other <- ["trace", "explore", "neighbours"], do: assert(tool["description"] =~ other)
    assert listed["neighbours"]["description"] =~ "paths"
    assert %{"readOnlyHint" => true, "openWorldHint" => false} = tool["annotations"]
  end
end

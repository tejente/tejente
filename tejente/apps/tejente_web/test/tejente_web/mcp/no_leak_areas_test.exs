defmodule TejenteWeb.Mcp.NoLeakAreasTest do
  # SPRINT-034: the no-leak battery, over MCP, in networks of simulation made by this test (never Laura's).
  # This half: what is closed answers as what is not there. The other one is `no_leak_doors_test.exs`.
  use TejenteWeb.Test.NoLeakCase, async: false

  @all ~w(publica comercial nominas direccion finanzas)
  @without_hidden ~w(publica comercial direccion)
  @hidden %{"finanzas" => "invisible", "nominas" => "invisible"}

  test "every tool of the server is in the battery", %{port: port} do
    w = World.build(port, areas: ["publica"])

    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(port, w.tokens["boss"], w.network, "tools/list")

    served = MapSet.new(tools, & &1["name"])
    called = w |> World.refs() |> World.calls() |> MapSet.new(&elem(&1, 1))
    assert MapSet.difference(served, called) == MapSet.new()
  end

  test "NL1 with and without a claim in an invisible area the answers are identical", %{
    port: port
  } do
    base = %{pub: :full, com: :full, dir: :claim}

    # the owner asks about `finanzas` in both (with its claim he is answered), and a chain of links goes
    # through it: `publica` depends on it and it depends on another claim of `publica`
    opts = [
      areas: @all,
      visibility: Map.put(@hidden, "comercial", "discoverable"),
      asked: [:fin],
      links: [pub: :fin, fin: :far]
    ]

    base = Map.put(base, :far, :claim)

    with_claim = World.build(port, [content: Map.put(base, :fin, :claim)] ++ opts)
    without = World.build(port, [content: base] ++ opts)

    # the chain is there for who reads it, and not even a count of it for who does not
    args = %{"from" => with_claim.ids["pub_claim"], "to" => with_claim.ids["far_claim"]}
    assert [_] = World.ok(World.as(with_claim, "boss", "paths", args))["paths"]

    assert %{"paths" => [], "hiddenPaths" => 0} =
             World.ok(World.as(with_claim, "asker", "paths", args))

    same!(World.run(with_claim), World.run(without))
  end

  test "NL1 a phase of an area the actor does not see answers as a phase that does not exist", %{
    port: port
  } do
    w =
      World.build(port,
        areas: @all,
        visibility: @hidden,
        content: %{pub: :full, fin: :full}
      )

    for {tool, args} <- [
          {"pending", %{}},
          {"pending", %{"summary" => true}},
          {"work", %{"action" => "search"}}
        ] do
      ask = fn zone ->
        World.as(w, "asker", tool, Map.put(args, "phase", "#{World.word(zone)} draft"))
        |> World.normalize(w)
      end

      assert ask.(:fin) == ask.(:nom), tool
    end

    # the world does hold what is hidden: its owner is told of the phase and of the stuck case
    boss = fn tool, args -> World.ok(World.as(w, "boss", tool, args)) end

    assert %{"total" => 1} =
             boss.("work", %{"action" => "search", "phase" => "#{World.word(:fin)} draft"})

    assert %{"totals" => %{"total" => 1}} = boss.("pending", %{"types" => ["case"]})
  end

  test "NL2 an invisible area with everything in it answers as an area that was never there", %{
    port: port
  } do
    content = %{pub: :full, com: :full, dir: :claim, fin: :full, nom: :full}
    visibility = Map.put(@hidden, "comercial", "discoverable")

    opts = [content: content, visibility: visibility, asked: [:pub, :com, :dir, :fin, :nom]]
    hidden = World.build(port, [areas: @all] ++ opts)
    absent = World.build(port, [areas: @without_hidden] ++ opts)

    same!(World.run(hidden), World.run(absent))
  end

  # A concession leaves its own trace (the request, its grant and the notice to who asked); everything
  # else must be again what it was for whom never had it.
  @trace_of_a_grant [
    "whoami",
    "handoff inbox",
    "handoff inbox page",
    "access list",
    "access list comercial"
  ]

  defp take_grant_handoffs(w) do
    %{"handoffs" => handoffs} =
      World.ok(World.as(w, "asker", "handoff", %{"action" => "inbox"}))

    assert [_ | _] = handoffs

    for handoff <- handoffs do
      assert %{"anchor" => %{"type" => "access_request"}} = handoff

      World.ok(
        World.as(w, "asker", "handoff", %{
          "action" => "ack",
          "requestId" => unique("req"),
          "handoffId" => handoff["handoffId"]
        })
      )
    end
  end

  test "NL6 once the concession expires the battery without access holds again", %{port: port} do
    visibility = Map.put(@hidden, "comercial", "discoverable")
    content = %{pub: :full, com: :full, ofe: :full, nom: :claim, dir: :claim}
    areas = ~w(publica comercial ofertas nominas direccion finanzas)

    build = fn ->
      World.build(port,
        areas: areas,
        content: content,
        visibility: visibility,
        asked: [:pub, :com, :ofe, :nom, :dir]
      )
    end

    never = build.()
    expired = build.()
    World.grant(expired, "comercial", DateTime.add(now(), 3600))
    claim = %{"id" => expired.ids["com_claim"]}
    assert %{error?: false} = World.as(expired, "asker", "get_claim", claim)

    ControlledClock.set(DateTime.add(now(), 3601))
    assert %{error?: true} = World.as(expired, "asker", "get_claim", claim)

    # the handoff the network sent about the grant is its trace: taken, `pending` answers as to who never had it
    take_grant_handoffs(expired)

    differences = World.differences(World.run(expired), World.run(never))
    unexpected = Enum.reject(differences, fn {label, _, _} -> label in @trace_of_a_grant end)
    assert unexpected == [], report(unexpected)
  end
end

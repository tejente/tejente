defmodule TejenteWeb.Mcp.DiscoverableDoorsTest do
  # SPRINT-032 (DS1-DS9, ADR-068): the level the owner sets, the door in `search`, the directed gap and
  # the doors in the area views, over MCP, in networks of simulation made by this test (never Laura's).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @admin ~w(knowledge.area.read knowledge.claim.read knowledge.claim.propose knowledge.claim.decide
            knowledge.claim.explore knowledge.gap.report knowledge.entity.read knowledge.entity.write
            knowledge.pointer.read knowledge.pointer.write knowledge.work.read knowledge.work.write
            networks.area.manage networks.member.manage networks.role.read networks.role.write)

  # the one who asks: an agent with no role, and no admin flag
  @asker ~w(knowledge.area.read knowledge.claim.read knowledge.claim.explore knowledge.gap.report
            knowledge.entity.read knowledge.pointer.read knowledge.work.read networks.area.manage)

  @areas [
    %{
      "id" => "comercial",
      "owner" => "role:boss",
      "description" => "Clients, offers and discounts.",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:boss"}
    },
    %{
      "id" => "finanzas",
      "owner" => "role:boss",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:boss"}
    },
    %{
      "id" => "nominas",
      "parent" => "finanzas",
      "owner" => "role:boss",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:boss"}
    }
  ]

  # words chosen so that the hashing embedder separates them: a question matches its own claim and
  # nothing else (checked with the same embedder the server uses in tests)
  @comercial "Wholesale clients receive twelve percent discount."
  @finanzas "Fiscal year closes thirty first March."
  @nominas "Payroll paid twenty eighth monthly."
  # second best for the question of `comercial`: above the bar, below it in the ranking
  @ventas "Wholesale clients receive a discount on orders."

  @q_comercial "Wholesale clients receive discount percent?"
  @q_finanzas "Fiscal year closes thirty first when?"
  @q_nominas "Payroll paid twenty eighth when?"
  @q_unrelated "Zeppelins fly above bakery."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    {:ok, port: port, new_world: fn -> world(port) end}
  end

  defp world(port) do
    network = create_network(unique("doors"), @areas)

    tokens = %{
      "admin" => member(network, "root", :person, [], @admin, true),
      "boss" => member(network, "boss", :person, ["role:boss"], @admin, false),
      "asker" => member(network, "asker", :agent, [], @asker, false)
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    %{network: network, call: call, tokens: tokens, port: port}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  defp publish(w, area, text) do
    ok(
      w.call.("boss", "propose", %{
        "requestId" => unique("pub"),
        "type" => "new",
        "area" => area,
        "text" => text,
        "source" => %{"location" => "drive://#{area}", "excerpt" => text}
      })
    )["claimId"]
  end

  defp visibility(w, who, area, value) do
    w.call.(who, "manage_areas", %{
      "action" => "update",
      "areaId" => area,
      "visibility" => value
    })
  end

  defp search(w, who, question), do: w.call.(who, "search", %{"question" => question})

  # --- DS1: who sets the level -------------------------------------------------

  test "DS1 the owner of the area and the admin set its visibility; who asks cannot", %{
    new_world: new_world
  } do
    w = new_world.()

    # who asks cannot: it is neither the owner nor an admin, even holding the capability of the tool
    assert {code, message} = refused(visibility(w, "asker", "comercial", "discoverable"))
    assert code == "forbidden"
    assert message =~ "owner" or message =~ "admin"

    # the owner of the area sets it without being an admin of the network
    assert %{"visibility" => "discoverable"} =
             ok(visibility(w, "boss", "comercial", "discoverable"))

    # and the admin of the network sets another one
    assert %{"visibility" => "invisible"} = ok(visibility(w, "admin", "finanzas", "invisible"))

    # the change is kept in the history of the owner role of the area
    history = ok(w.call.("admin", "role", %{"action" => "get", "id" => "role:boss"}))["history"]
    assert Enum.any?(history, &(&1["action"] == "area_visibility"))

    # an unknown area does not exist, and only the admin of the network is told so
    assert {"not_found", _} = refused(visibility(w, "admin", "ghost", "discoverable"))
  end

  test "DS1 who is neither the owner nor an admin gets the same refusal for an area that exists and for one that does not",
       %{new_world: new_world} do
    w = new_world.()
    ok(visibility(w, "boss", "comercial", "discoverable"))
    ok(visibility(w, "boss", "finanzas", "invisible"))

    # the asker holds the capability of the tool, administers nothing and owns no area
    answers =
      for id <- ~w(comercial finanzas nominas ghost),
          do: refused(visibility(w, "asker", id, "discoverable"))

    assert answers |> Enum.map(&elem(&1, 0)) |> Enum.uniq() == ["forbidden"]
    assert answers |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 1

    {_code, message} = hd(answers)
    refute message =~ "role:"
    refute message =~ "finanzas"
  end

  test "DS1 a sub-area is never more open than its parent", %{new_world: new_world} do
    w = new_world.()

    assert %{"visibility" => "invisible"} = ok(visibility(w, "boss", "finanzas", "invisible"))

    assert {code, message} = refused(visibility(w, "boss", "nominas", "discoverable"))
    assert code == "invalid_matrix"
    assert message =~ "finanzas" and message =~ "invisible"

    # and the level can be read back
    assert %{"visibility" => "invisible"} = ok(visibility(w, "boss", "nominas", "invisible"))
  end

  test "DS1 visibility travels alone and takes only the three levels", %{new_world: new_world} do
    w = new_world.()

    assert {code, message} =
             refused(
               w.call.("boss", "manage_areas", %{
                 "action" => "update",
                 "areaId" => "comercial",
                 "visibility" => "discoverable",
                 "description" => "Changed too"
               })
             )

    assert code == "invalid_input"
    assert message =~ "visibility"

    assert {"invalid_input", message} = refused(visibility(w, "boss", "comercial", "half-open"))
    assert message =~ "invisible" and message =~ "discoverable" and message =~ "open"
  end

  # --- DS2, DS3: the door in search --------------------------------------------

  test "DS2 an agent without permission gets a door of the discoverable area and nothing of the invisible one",
       %{new_world: new_world} do
    w = new_world.()
    _comercial = publish(w, "comercial", @comercial)
    publish(w, "finanzas", @finanzas)

    ok(visibility(w, "boss", "comercial", "discoverable"))
    ok(visibility(w, "boss", "finanzas", "invisible"))

    body = ok(search(w, "asker", @q_comercial))

    assert body["answered"] == false
    assert body["outcome"] == "none"
    assert body["results"] == []

    assert [door] = body["doors"]
    assert door["area"] == "comercial"
    assert door["owner"] == "role:boss"
    assert door["visibility"] == "discoverable"
    assert door["description"] == "Clients, offers and discounts."
    assert door["notice"] =~ "knowledge about this question"
    assert body["guidance"] =~ "report_gap"
    assert body["guidance"] =~ "access"

    # nothing of the invisible area, and no difference against a network that never had its claim
    other = new_world.()
    publish(other, "comercial", @comercial)
    ok(visibility(other, "boss", "comercial", "discoverable"))
    ok(visibility(other, "boss", "finanzas", "invisible"))

    assert ok(search(w, "asker", @q_finanzas)) == ok(search(other, "asker", @q_finanzas))
  end

  test "DS3 a door carries no text, no id, no score, no count and no type of the claim", %{
    new_world: new_world
  } do
    w = new_world.()
    comercial = publish(w, "comercial", @comercial)
    ok(visibility(w, "boss", "comercial", "discoverable"))

    body = ok(search(w, "asker", @q_comercial))

    # the whole answer, not only the door
    assert MapSet.new(Map.keys(body)) ==
             MapSet.new(["answered", "outcome", "results", "doors", "guidance"])

    assert [door] = body["doors"]

    assert MapSet.new(Map.keys(door)) ==
             MapSet.new(["area", "owner", "visibility", "description", "notice"])

    text = JSON.encode!(body)
    refute text =~ comercial
    refute text =~ "twelve"
    refute text =~ "score"
    refute text =~ "\"count"
    refute text =~ "claim_"
    refute text =~ "active"

    # one door per area, however many claims answer there
    publish(w, "comercial", "Wholesale clients receive twelve percent discount on orders.")
    assert length(ok(search(w, "asker", @q_comercial))["doors"]) == 1
  end

  test "DS4 a question that has nothing to do with the area opens no door", %{
    new_world: new_world
  } do
    w = new_world.()
    publish(w, "comercial", @comercial)
    ok(visibility(w, "boss", "comercial", "discoverable"))

    body = ok(search(w, "asker", @q_unrelated))
    refute Map.has_key?(body, "doors")
  end

  test "DS4 a claim out of the scope of the question opens no door", %{new_world: new_world} do
    w = new_world.()

    ok(
      w.call.("boss", "propose", %{
        "requestId" => unique("pub"),
        "type" => "new",
        "area" => "comercial",
        "text" => @comercial,
        "source" => %{"location" => "drive://comercial", "excerpt" => @comercial},
        "scope" => %{"country" => "AR"}
      })
    )

    ok(visibility(w, "boss", "comercial", "discoverable"))

    body =
      ok(
        w.call.("asker", "search", %{"question" => @q_comercial, "scope" => %{"country" => "ES"}})
      )

    refute Map.has_key?(body, "doors")

    # the same question, without a scope, opens it
    assert [%{"area" => "comercial"}] = ok(search(w, "asker", @q_comercial))["doors"]
  end

  test "DS4 the door uses the same cut as the visible search", %{new_world: new_world} do
    w = new_world.()

    ok(
      w.call.("admin", "manage_areas", %{
        "action" => "create",
        "id" => "ventas",
        "owner" => "role:boss",
        "policy" => %{"level" => "open", "defaultVisibility" => "role:boss"}
      })
    )

    publish(w, "comercial", @comercial)
    publish(w, "ventas", @ventas)
    ok(visibility(w, "boss", "comercial", "discoverable"))
    ok(visibility(w, "boss", "ventas", "discoverable"))

    doors = fn limit ->
      ok(w.call.("asker", "search", %{"question" => @q_comercial, "limit" => limit}))
      |> Map.fetch!("doors")
      |> Enum.map(& &1["area"])
    end

    # both claims are above the bar and both are in the cut of two
    assert doors.(2) == ["comercial", "ventas"]

    # the search cuts at one: the claim of `ventas` is above the bar but below the cut, so no door
    assert doors.(1) == ["comercial"]
  end

  test "DS2 a door changes neither answered, outcome nor the gaps", %{new_world: new_world} do
    door = new_world.()
    publish(door, "comercial", @comercial)
    ok(visibility(door, "boss", "comercial", "discoverable"))

    hidden = new_world.()
    publish(hidden, "comercial", @comercial)
    ok(visibility(hidden, "boss", "comercial", "invisible"))

    for w <- [door, hidden], do: search(w, "asker", @q_comercial)

    for w <- [door, hidden] do
      body = ok(search(w, "asker", @q_comercial))
      assert body["answered"] == false
      assert body["outcome"] == "none"
    end

    gaps = fn w ->
      ok(w.call.("boss", "explore", %{"mode" => "to_review", "list" => "predicted"}))["totals"]
    end

    assert gaps.(door) == gaps.(hidden)
  end

  # --- DS5: invisible stays invisible ------------------------------------------

  test "DS5 a question that only lives in an invisible sub-area answers as if nothing existed", %{
    new_world: new_world
  } do
    with_claim = new_world.()
    publish(with_claim, "nominas", @nominas)
    ok(visibility(with_claim, "boss", "finanzas", "discoverable"))
    ok(visibility(with_claim, "boss", "nominas", "invisible"))

    without = new_world.()
    ok(visibility(without, "boss", "finanzas", "discoverable"))
    ok(visibility(without, "boss", "nominas", "invisible"))

    assert ok(search(with_claim, "asker", @q_nominas)) == ok(search(without, "asker", @q_nominas))
  end

  # --- DS6: the directed gap ---------------------------------------------------

  test "DS6 report_gap takes a discoverable area, the owner sees the gap and nothing comes back",
       %{new_world: new_world} do
    w = new_world.()
    publish(w, "comercial", @comercial)
    publish(w, "finanzas", @finanzas)
    ok(visibility(w, "boss", "comercial", "discoverable"))
    ok(visibility(w, "boss", "finanzas", "invisible"))

    question = "Which payment terms do wholesale clients get?"

    body =
      ok(
        w.call.("asker", "report_gap", %{
          "requestId" => unique("gap"),
          "question" => question,
          "suggestedArea" => "comercial"
        })
      )

    assert body["area"] == "comercial"
    assert body["assignedTo"] == "role:boss"
    refute JSON.encode!(body) =~ "twelve"

    # a door area only confirms the gap and the area: never whether the question was already there nor
    # how many asked it
    assert MapSet.new(Map.keys(body)) == MapSet.new(["gapId", "area", "assignedTo"])

    # the owner of the area finds it in the queue, and in the totals of the queue
    queue = ok(w.call.("boss", "explore", %{"mode" => "to_review", "list" => "gaps"}))
    assert Enum.any?(queue["gaps"], &(&1["question"] == question and &1["area"] == "comercial"))
    assert queue["totals"]["gaps"] >= 1

    # the answer for an area the asker reads keeps its shape
    seen =
      ok(
        w.call.("boss", "report_gap", %{
          "requestId" => unique("gap"),
          "question" => "Which payment terms do wholesale clients get in January?",
          "suggestedArea" => "comercial"
        })
      )

    assert seen["count"] == 1
    assert seen["isNew"] == true
    assert seen["area"] == "comercial"

    # an invisible area is refused as before
    assert {"area_not_found", _} =
             refused(
               w.call.("asker", "report_gap", %{
                 "requestId" => unique("gap"),
                 "question" => "Which bank does the company use?",
                 "suggestedArea" => "finanzas"
               })
             )
  end

  # --- DS7: the doors in the area views ----------------------------------------

  test "DS7 list_areas shows discoverable areas as doors and nothing of the invisible ones", %{
    new_world: new_world
  } do
    w = new_world.()
    publish(w, "comercial", @comercial)
    ok(visibility(w, "boss", "comercial", "discoverable"))
    ok(visibility(w, "boss", "finanzas", "invisible"))

    areas = ok(w.call.("asker", "list_areas", %{}))["areas"]

    assert [door] = Enum.filter(areas, &(&1["id"] == "comercial"))
    assert door["owner"] == "role:boss"
    assert door["visibility"] == "discoverable"
    assert door["description"] == "Clients, offers and discounts."
    refute Map.has_key?(door, "counts")
    refute Map.has_key?(door, "policy")
    refute Map.has_key?(door, "writePolicy")

    refute Enum.any?(areas, &(&1["id"] in ["finanzas", "nominas"]))

    # an invisible root answers as one that does not exist: same code, same words with the id it was given
    root = fn id ->
      {code, message} = refused(w.call.("asker", "list_areas", %{"root" => id}))
      {code, String.replace(message, id, "X")}
    end

    assert root.("finanzas") == root.("ghost")
  end

  # --- DS8: entities, pointers and works inherit the level ---------------------

  test "DS8 entities of a discoverable area are not in the answer and open no door", %{
    new_world: new_world
  } do
    w = new_world.()

    ok(
      w.call.("boss", "entity", %{
        "action" => "types",
        "op" => "declare",
        "requestId" => unique("typ"),
        "area" => "comercial",
        "name" => "client",
        "kind" => "generic"
      })
    )

    ok(
      w.call.("boss", "entity", %{
        "action" => "create",
        "requestId" => unique("ent"),
        "area" => "comercial",
        "type" => "client",
        "name" => "Zeppelin Logistics"
      })
    )

    ok(visibility(w, "boss", "comercial", "discoverable"))

    body = ok(search(w, "asker", "Which terms does Zeppelin Logistics have?"))
    refute Map.has_key?(body, "entities")
    refute Map.has_key?(body, "doors")

    assert ok(w.call.("asker", "entity", %{"action" => "search", "text" => "Zeppelin"}))["total"] ==
             0
  end

  test "DS8 pointers of a discoverable area are not in the answer and open no door", %{
    new_world: new_world
  } do
    w = new_world.()

    ok(
      w.call.("boss", "entity", %{
        "action" => "types",
        "op" => "declare",
        "requestId" => unique("typ"),
        "area" => "comercial",
        "name" => "system",
        "kind" => "system"
      })
    )

    entity =
      ok(
        w.call.("boss", "entity", %{
          "action" => "create",
          "requestId" => unique("ent"),
          "area" => "comercial",
          "type" => "system",
          "name" => "Zeppelin CRM"
        })
      )["entityId"]

    pointer =
      ok(
        w.call.("boss", "pointer", %{
          "action" => "create",
          "requestId" => unique("ptr"),
          "area" => "comercial",
          "destination" => entity,
          "name" => "Zeppelin orders",
          "description" => "Where the orders of Zeppelin Logistics live.",
          "mcp" => %{"name" => "zeppelin"},
          "tool" => "orders"
        })
      )["pointerId"]

    ok(
      w.call.("boss", "decide", %{
        "requestId" => unique("dec"),
        "ids" => [pointer],
        "action" => "approve"
      })
    )

    ok(visibility(w, "boss", "comercial", "discoverable"))

    body = ok(search(w, "asker", "Where do the Zeppelin orders live?"))
    refute Map.has_key?(body, "doors")
    refute JSON.encode!(body) =~ "zeppelin"

    assert ok(w.call.("asker", "pointer", %{"action" => "search", "text" => "Zeppelin"}))["total"] ==
             0

    assert {"not_found", _} =
             refused(w.call.("asker", "pointer", %{"action" => "get", "id" => pointer}))
  end

  test "DS8 works of a discoverable area are not in the answer and open no door", %{
    new_world: new_world
  } do
    w = new_world.()

    work =
      ok(
        w.call.("boss", "work", %{
          "action" => "create",
          "requestId" => unique("wrk"),
          "area" => "comercial",
          "title" => "Zeppelin renewal"
        })
      )["workId"]

    ok(visibility(w, "boss", "comercial", "discoverable"))

    body = ok(search(w, "asker", "What is the Zeppelin renewal about?"))
    refute Map.has_key?(body, "doors")
    refute Map.has_key?(body, "open_work")
    refute JSON.encode!(body) =~ "Zeppelin"

    assert ok(w.call.("asker", "work", %{"action" => "search", "text" => "Zeppelin"}))["total"] ==
             0

    assert {"not_found", _} =
             refused(w.call.("asker", "work", %{"action" => "get", "id" => work}))
  end

  # --- DS9: the tools teach it --------------------------------------------------

  test "DS9 the descriptions, help and hints say the field and the way out", %{
    new_world: new_world
  } do
    w = new_world.()

    list = rpc(w.port, w.tokens["asker"], w.network, "tools/list")
    tools = list.message["result"]["tools"]

    described = Enum.find(tools, &(&1["name"] == "search"))
    assert described["description"] =~ "doors"

    described = Enum.find(tools, &(&1["name"] == "manage_areas"))
    assert described["description"] =~ "visibility"

    described = Enum.find(tools, &(&1["name"] == "report_gap"))
    assert described["description"] =~ "suggestedArea"

    help = ok(w.call.("asker", "help", %{"tool" => "manage_areas", "action" => "update"}))
    assert JSON.encode!(help) =~ "visibility"

    # ADR-049: an input error names the field and the way out
    assert {"invalid_input", message} =
             refused(
               w.call.("asker", "report_gap", %{
                 "requestId" => unique("x"),
                 "question" => "a question",
                 "area" => "comercial"
               })
             )

    assert message =~ "suggestedArea"
  end
end

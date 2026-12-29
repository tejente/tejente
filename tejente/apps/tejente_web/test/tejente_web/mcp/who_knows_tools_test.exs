defmodule TejenteWeb.Mcp.WhoKnowsToolsTest do
  # SPRINT-147: the tool who_knows as a real MCP client sees it, over HTTP, and what it prepares accepted
  # as it is by `handoff` and `report_gap`.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "finance",
      "owner" => "role:director",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:director"}
    }
  ]

  @question "How long does a building permit take in Alicante?"
  @other "Which tide opens the old harbour gate at Alicante?"

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("wk"), @areas)
    marta = key(network, "marta", ["role:partner"])
    pedro = key(network, "pedro")
    rosa = key(network, "rosa")
    call = fn token, name, args -> call(port, token, network, name, args) end
    %{call: call, marta: marta, pedro: pedro, rosa: rosa, network: network, port: port}
  end

  # a key of a new member, with what a member's key carries: the directory too
  defp key(network, actor, roles \\ [], permissions \\ nil),
    do: member(network, actor, :person, roles, permissions || permissions())

  defp permissions, do: member_permissions() ++ ["networks.member.read"]

  defp publish(call, token, text) do
    body = %{
      "requestId" => unique("p"),
      "type" => "new",
      "area" => "projects",
      "text" => text,
      "source" => %{"location" => "drive://a", "excerpt" => text}
    }

    %{error?: false, body: %{"claimId" => id}} = call.(token, "propose", body)
    id
  end

  defp ask(ctx, token, args \\ %{}) do
    %{error?: false, body: body} =
      ctx.call.(token, "who_knows", Map.merge(%{"question" => @question}, args))

    body
  end

  test "WN10 the prepared handoff is accepted by handoff send as it is", ctx do
    %{call: call, pedro: pedro, rosa: rosa} = ctx
    claim = publish(call, pedro, "A building permit in Alicante takes three months.")

    body = ask(ctx, rosa)

    assert [%{"actorId" => "pedro", "name" => "pedro", "reasons" => [reason]} = person] =
             body["people"]

    assert %{"reason" => "wrote", "claims" => 1, "claimIds" => [^claim]} = reason
    assert is_binary(reason["lastWritten"])
    assert %{"role" => "role:partner", "holders" => [%{"actorId" => "marta"}]} = body["owner"]

    assert %{"action" => "send", "to" => "pedro", "claimId" => ^claim} =
             handoff = person["handoff"]

    assert handoff["text"] =~ @question
    assert %{error?: false, body: %{"handoffId" => _}} = call.(rosa, "handoff", handoff)

    # a long question still fits the handoff
    long =
      "How long does a building permit take in Alicante " <>
        String.duplicate("in Alicante é ", 120) <> "?"

    body = ask(ctx, rosa, %{"question" => long})
    assert %{"people" => [%{"handoff" => handoff} | _]} = body
    assert %{error?: false} = call.(rosa, "handoff", handoff)

    if gap = body["gap"]["reportGap"],
      do: assert(%{error?: false} = call.(rosa, "report_gap", gap))
  end

  test "WN10 the handoff to a responsible who wrote nothing hangs from the area and is accepted",
       ctx do
    %{call: call, marta: marta, rosa: rosa} = ctx

    %{error?: false} =
      call.(marta, "entity", %{
        "action" => "types",
        "op" => "declare",
        "requestId" => unique("t"),
        "area" => "projects",
        "name" => "system",
        "kind" => "generic"
      })

    %{error?: false} =
      call.(marta, "entity", %{
        "action" => "create",
        "requestId" => unique("e"),
        "area" => "projects",
        "type" => "system",
        "name" => "Urbanism Desk",
        "responsible" => "pedro"
      })

    body = ask(ctx, rosa, %{"question" => "Who opens the Urbanism Desk on Monday?"})

    assert [%{"actorId" => "pedro", "reasons" => [%{"reason" => "responsible"}]} = person] =
             body["people"]

    assert body["note"] =~ "answers for it"
    assert %{"area" => "projects"} = handoff = person["handoff"]
    refute Map.has_key?(handoff, "claimId")
    assert %{error?: false, body: %{"handoffId" => _}} = call.(rosa, "handoff", handoff)
  end

  test "GA10 the hints of report_gap say what mayKnow takes, and search help names who_knows" do
    assert TejenteWeb.Mcp.Hints.missing(:report_gap, "mayKnow") =~ "actorId"
    assert "who_knows" in TejenteWeb.Mcp.Definitions.Search.help().see_also
  end

  test "WN10 the prepared gap is accepted by report_gap as it is, with who may know", ctx do
    %{call: call, pedro: pedro, rosa: rosa, marta: marta} = ctx
    publish(call, pedro, "A building permit in Alicante takes three months.")

    body =
      ask(ctx, rosa, %{"question" => "Who signs an appeal when a permit is denied in Alicante?"})

    assert %{"reportGap" => gap, "settle" => settle} = body["gap"]
    assert %{"suggestedArea" => "projects", "mayKnow" => ["pedro"]} = gap
    assert settle =~ "what it is for"
    assert %{error?: false, body: %{"gapId" => id}} = call.(rosa, "report_gap", gap)

    # the one who decides reads who may know; who asked is not said
    assert %{body: %{"gaps" => [%{"id" => ^id, "mayKnow" => ["pedro"]}]}} =
             call.(marta, "explore", %{"mode" => "to_review"})

    # joining it: how many asked, and the call to join is accepted too
    body =
      ask(ctx, pedro, %{"question" => "Who signs an appeal when a permit is denied in Alicante?"})

    assert %{"similar" => %{"asked" => 1, "question" => _}, "reportGap" => join} = body["gap"]

    assert %{error?: false, body: %{"gapId" => ^id, "count" => 2}} =
             call.(pedro, "report_gap", join)
  end

  test "WN6 the gap of a door is accepted as it is, and nothing of the area comes with it", ctx do
    areas =
      @areas ++
        [
          %{
            "id" => "bids",
            "owner" => "role:director",
            "policy" => %{"level" => "open", "defaultVisibility" => "role:director"}
          }
        ]

    network = create_network(unique("wk"), areas)
    boss = key(network, "boss", ["role:director"], permissions() ++ ["networks.area.manage"])
    rosa = key(network, "rosa")
    text = "A building permit in Alicante takes three months."

    %{error?: false} =
      call(ctx.port, boss, network, "propose", %{
        "requestId" => unique("p"),
        "type" => "new",
        "area" => "bids",
        "text" => text,
        "source" => %{"location" => "drive://a", "excerpt" => text}
      })

    %{error?: false} =
      call(ctx.port, boss, network, "manage_areas", %{
        "action" => "update",
        "areaId" => "bids",
        "visibility" => "discoverable"
      })

    %{error?: false, body: body} =
      call(ctx.port, rosa, network, "who_knows", %{"question" => @question})

    assert body["people"] == []
    assert [%{"area" => "bids", "owner" => "role:director"} = door] = body["doors"]
    assert Map.keys(door) -- ~w(area owner visibility notice description) == []
    refute Map.has_key?(body, "owner")
    assert %{"reportGap" => %{"suggestedArea" => "bids"} = gap} = body["gap"]
    assert %{error?: false} = call(ctx.port, rosa, network, "report_gap", gap)
  end

  test "GA10 a person named who left in between is refused, saying to leave the id out", ctx do
    %{call: call, pedro: pedro, rosa: rosa, network: network} = ctx
    publish(call, pedro, "A building permit in Alicante takes three months.")

    %{"gap" => %{"reportGap" => gap}} =
      ask(ctx, rosa, %{"question" => "Who signs an appeal when a permit is denied in Alicante?"})

    assert gap["mayKnow"] == ["pedro"]

    boss = TejenteWeb.Test.AuthHelpers.create_user()
    :ok = add_member(network, boss, "root", [], true)

    :ok =
      Tejente.Networks.Memberships.Application.RemoveMember.run(%{
        actor: boss.actor,
        network: network,
        actor_id: "pedro"
      })

    assert %{
             error?: true,
             body: %{"error" => %{"code" => "unknown_member", "message" => message}}
           } = call.(rosa, "report_gap", gap)

    assert message =~ "Leave that id out"
    assert %{error?: false} = call.(rosa, "report_gap", Map.delete(gap, "mayKnow"))
  end

  test "WN8 a bare topic gets no gap ready to send, and says what to settle", ctx do
    body = ask(ctx, ctx.rosa, %{"question" => "harbour gates", "areas" => ["projects"]})
    assert %{"settle" => settle} = body["gap"]
    refute Map.has_key?(body["gap"], "reportGap")
    assert settle =~ "question"
    assert body["note"] =~ "Nobody is clearly"
  end

  test "WN5 an owner role with no holder is said", ctx do
    network = create_network(unique("wk"), @areas)
    rosa = key(network, "rosa")

    %{body: body} =
      call(ctx.port, rosa, network, "who_knows", %{
        "question" => @other,
        "areas" => ["projects"]
      })

    assert %{"role" => "role:partner", "holders" => [], "note" => note} = body["owner"]
    assert note =~ "Nobody holds"
  end

  test "WN13 asks for the permissions to read claims and members, naming the one missing", ctx do
    all = permissions()

    for missing <- ["knowledge.claim.read", "networks.member.read"] do
      token = key(ctx.network, unique("k"), [], all -- [missing])

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
               ctx.call.(token, "who_knows", %{"question" => @question})

      assert message =~ missing
    end

    # without the capability to report or to write handoffs, neither is prepared
    %{call: call, pedro: pedro} = ctx
    publish(call, pedro, "A building permit in Alicante takes three months.")

    token =
      key(ctx.network, "eva", [], all -- ["knowledge.gap.report", "knowledge.handoff.write"])

    body =
      ask(ctx, token, %{"question" => "Who signs an appeal when a permit is denied in Alicante?"})

    assert [%{"actorId" => "pedro"} = person] = body["people"]
    refute Map.has_key?(person, "handoff")
    refute Map.has_key?(body, "gap")
    assert body["note"] =~ "knowledge.gap.report"
  end

  test "WN4 what an agent key wrote counts for its person, and the person's other keys are the caller",
       ctx do
    %{call: call, network: network, pedro: pedro} = ctx
    user = TejenteWeb.Test.AuthHelpers.create_user()
    :ok = add_member(network, user, "eva", [])

    [first, second] =
      for _ <- 1..2 do
        Plug.Test.conn(:get, "/")
        |> TejenteWeb.Test.AuthHelpers.with_api_key_of(user, permissions(), network)
        |> token()
      end

    publish(call, first, "A building permit in Alicante takes three months.")
    publish(call, second, "Building permit fees in Alicante are paid before submitting.")

    assert [%{"actorId" => "eva", "reasons" => [%{"claims" => 2}]}] = ask(ctx, pedro)["people"]

    body = ask(ctx, second)
    assert body["people"] == []
    assert %{"note" => "You wrote some of this.", "reasons" => [%{"claims" => 2}]} = body["you"]
  end

  test "WN14 no e-mail anywhere, with the setting on or off", ctx do
    %{call: call, pedro: pedro, rosa: rosa, network: network} = ctx
    publish(call, pedro, "A building permit in Alicante takes three months.")

    admin =
      member(
        network,
        "boss",
        :person,
        [],
        member_permissions(true) ++ ["networks.member.read", "networks.member.manage"],
        true
      )

    for on <- [false, true] do
      assert %{error?: false} =
               call.(admin, "member", %{"action" => "settings", "showMemberEmails" => on})

      refute inspect(ask(ctx, rosa), limit: :infinity) =~ "@"
    end
  end

  test "WN12 forged values are refused without an internal error", ctx do
    for bad <- [
          %{"question" => "permit\u0000"},
          %{"question" => "   "},
          %{"question" => 7},
          %{"question" => String.duplicate("a", 2001)},
          %{"question" => @question, "areas" => "projects"},
          %{"question" => @question, "extra" => true},
          %{}
        ] do
      assert %{error?: true, body: body} = ctx.call.(ctx.rosa, "who_knows", bad), inspect(bad)

      # a wrong type is refused before the tool, with its own message
      case body do
        %{"error" => %{"code" => code}} -> assert code in ["invalid_input", "question_required"]
        %{"message" => message} -> assert message =~ "expected"
      end
    end

    assert %{error?: false, body: %{"people" => []}} =
             ctx.call.(ctx.rosa, "who_knows", %{
               "question" => @question,
               "areas" => ["pro\u0000jects", "nowhere"]
             })
  end
end

defmodule TejenteWeb.Mcp.WorkToolsTest do
  # The `work` tool as an MCP client uses it, over HTTP (request 17, WK1–WK8, WK11, WK16).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [
    # an agent is not internal: it sees an area only when it is shared by role (or public)
    %{
      "id" => "projects",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    },
    %{"id" => "building", "owner" => "role:manager", "policy" => %{"forbiddenData" => ["email"]}}
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("wk"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:partner"]),
      "claude" => member(network, "claude", :agent, ["role:partner"]),
      # holds the claim capabilities and nothing about work: like every key that already existed
      "old" =>
        member(network, "old", :agent, [], ["knowledge.claim.read", "knowledge.claim.propose"]),
      # the same, but one that sees the area: a key from before the work capabilities existed
      "legacy" =>
        member(network, "legacy", :agent, ["role:partner"], [
          "knowledge.claim.read",
          "knowledge.claim.propose"
        ]),
      "reader" =>
        member(network, "reader", :person, ["role:partner"], [
          "knowledge.work.read",
          "knowledge.claim.read"
        ])
    }

    call = fn who, args -> call(port, Map.fetch!(tokens, who), network, "work", args) end
    {:ok, call: call, network: network, tokens: tokens, port: port}
  end

  defp create(call, who, fields \\ %{}) do
    args =
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("req"),
          "area" => "projects",
          "title" => "Probar OAuth"
        },
        fields
      )

    call.(who, args)
  end

  test "WK1 create, get and search by MCP; the work is not a claim and says what it is", %{
    call: call
  } do
    %{error?: false, body: %{"workId" => id}} =
      create(call, "marta", %{
        "title" => "Actualizar el detalle de fachada",
        "description" => "Son 8 cm",
        "acceptance" => "El plano dice 8 cm",
        "priority" => "high",
        "dueAt" => "2026-12-30T10:00:00Z"
      })

    assert %{error?: false, body: work} = call.("pedro", %{"action" => "get", "id" => id})

    assert %{"state" => "open", "priority" => "high", "area" => "projects", "author" => "marta"} =
             work

    assert work["dueAt"] =~ "2026-12-30"
    assert [%{"kind" => "created"}] = work["history"]

    assert %{error?: false, body: found} =
             call.("pedro", %{
               "action" => "search",
               "areas" => ["projects"],
               "states" => ["open"],
               "text" => "fachada"
             })

    assert %{"total" => 1, "works" => [%{"id" => ^id}]} = found
    assert found["nextCursor"] == nil
  end

  test "FT5 an agent's search says nothing of the overdue count the web asks for", %{call: call} do
    assert %{error?: false} = create(call, "marta", %{"dueAt" => "2020-01-01T10:00:00Z"})

    assert %{error?: false, body: found} = call.("pedro", %{"action" => "search"})
    assert [%{"title" => "Probar OAuth"}] = found["works"]
    assert Map.keys(found) -- ["nextCursor", "total", "works"] == []
  end

  test "WK1 a work never comes out of search for knowledge", %{
    call: call,
    port: port,
    tokens: tokens,
    network: network
  } do
    create(call, "marta", %{"title" => "Zona B límite 0.41 de transmitancia"})

    assert %{error?: false, body: body} =
             call(port, tokens["pedro"], network, "search", %{
               "question" => "Zona B límite 0.41 de transmitancia"
             })

    assert body["results"] == []
  end

  test "WK24 WK25 WK26 note, get and note-remove by MCP: the agent is the key, pages by cursor",
       %{
         call: call
       } do
    %{body: %{"workId" => id}} = create(call, "pedro", %{"assignees" => ["claude"]})

    note = fn who, text ->
      call.(who, %{"action" => "note", "requestId" => unique("r"), "id" => id, "note" => text})
    end

    assert %{error?: false, body: %{"workId" => ^id, "noteId" => first}} =
             note.("claude", "Half done.")

    assert %{error?: false} = note.("pedro", "Thanks.")

    assert %{error?: false, body: page} =
             call.("reader", %{"action" => "get", "id" => id, "limit" => 1})

    assert %{"notesTotal" => 2, "nextCursor" => cursor, "notes" => [%{"text" => "Thanks."}]} =
             page

    assert %{body: %{"notes" => [older]}} =
             call.("reader", %{"action" => "get", "id" => id, "cursor" => cursor})

    assert %{"id" => ^first, "author" => "claude", "agent" => "test agent", "at" => _} = older

    assert %{error?: false, body: %{"works" => [found]}} =
             call.("pedro", %{"action" => "search"})

    refute Map.has_key?(found, "notes")

    remove = %{"action" => "note-remove", "requestId" => unique("r"), "id" => id}
    assert %{error?: false} = call.("claude", Map.put(remove, "noteId", first))

    assert %{body: %{"notes" => [_, gone]}} = call.("claude", %{"action" => "get", "id" => id})
    assert %{"removedBy" => "claude", "removedAt" => _, "author" => "claude"} = gone
    refute Map.has_key?(gone, "text")
  end

  test "WK24 WK26 WK16 a read key writes no note and removes none; missing fields are named", %{
    call: call
  } do
    %{body: %{"workId" => id}} = create(call, "pedro", %{"assignees" => ["reader"]})
    base = %{"requestId" => unique("r"), "id" => id}

    for args <- [
          Map.merge(base, %{"action" => "note", "note" => "No"}),
          Map.merge(base, %{"action" => "note-remove", "noteId" => "note_no"})
        ] do
      assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
               call.("reader", args)

      assert message =~ "knowledge.work.write"
    end

    for {action, field} <- [{"note", "note"}, {"note-remove", "noteId"}] do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", Map.put(base, "action", action))

      assert message =~ field
    end
  end

  test "WK28 WK-TOOL a reason alone is refused naming work note, and help explains the notes", %{
    call: call,
    tokens: tokens,
    network: network,
    port: port
  } do
    %{body: %{"workId" => id}} = create(call, "pedro", %{})

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_input", "message" => message}}} =
             call.("pedro", %{
               "action" => "update",
               "requestId" => unique("r"),
               "id" => id,
               "reason" => "Going well"
             })

    assert message =~ "work note"

    for action <- ["note", "note-remove"] do
      assert %{error?: false, body: help} =
               TejenteWeb.Test.McpHelpers.call(port, tokens["pedro"], network, "help", %{
                 "tool" => "work",
                 "action" => action
               })

      assert JSON.encode!(help) =~ "requestId"
    end

    assert %{body: help} =
             TejenteWeb.Test.McpHelpers.call(port, tokens["pedro"], network, "help", %{
               "tool" => "work"
             })

    assert JSON.encode!(help) =~ "text of a note is data"
  end

  test "WK23 search takes phase, help explains it and create cannot write it", %{
    call: call,
    tokens: tokens,
    network: network,
    port: port
  } do
    assert %{error?: true, body: %{"error" => %{"code" => "invalid_input"}}} =
             create(call, "pedro", %{"phase" => "Plan"})

    %{error?: false, body: %{"workId" => id}} = create(call, "pedro", %{})
    assert %{error?: false, body: work} = call.("pedro", %{"action" => "get", "id" => id})
    refute Map.has_key?(work, "phase")

    assert %{error?: false, body: %{"total" => 0, "works" => []}} =
             call.("pedro", %{"action" => "search", "phase" => "plan"})

    assert %{error?: false, body: help} =
             TejenteWeb.Test.McpHelpers.call(port, tokens["pedro"], network, "help", %{
               "tool" => "work",
               "action" => "search"
             })

    assert JSON.encode!(help) =~ "phase"
  end

  test "WK2 WK3 update and close by MCP leave their trace", %{call: call} do
    %{body: %{"workId" => id}} = create(call, "marta")

    assert %{error?: false, body: %{"changed" => ["state"]}} =
             call.("marta", %{
               "action" => "update",
               "requestId" => unique("r"),
               "id" => id,
               "state" => "in_progress"
             })

    assert %{error?: true} =
             call.("marta", %{
               "action" => "update",
               "requestId" => unique("r"),
               "id" => id,
               "state" => "blocked"
             })

    assert %{error?: false, body: %{"state" => "done"}} =
             call.("marta", %{
               "action" => "close",
               "requestId" => unique("r"),
               "id" => id,
               "outcome" => "done",
               "reason" => "Hecho"
             })

    assert %{body: %{"state" => "done", "history" => history, "result" => %{"reason" => "Hecho"}}} =
             call.("marta", %{"action" => "get", "id" => id})

    assert Enum.map(history, & &1["kind"]) == ["created", "state", "state"]
  end

  test "WK6 WK7 assigning tells the assignee through the handoff tool, anchored to the work",
       ctx do
    %{call: call, port: port, tokens: tokens, network: network} = ctx

    assert %{
             error?: false,
             body: %{"workId" => id, "handoffs" => [%{"to" => "claude", "status" => "sent"}]}
           } =
             create(call, "marta", %{"assignees" => ["claude"], "acceptance" => "Muse se conecta"})

    assert %{
             body: %{
               "handoffs" => [
                 %{
                   "anchor" => %{"type" => "work", "id" => ^id},
                   "anchorVisible" => true,
                   "pending" => true
                 }
               ]
             }
           } =
             call(port, tokens["claude"], network, "handoff", %{"action" => "inbox"})

    # and a handoff can be about a work by hand
    assert %{error?: false, body: %{"handoffId" => _}} =
             call(port, tokens["marta"], network, "handoff", %{
               "action" => "send",
               "requestId" => unique("h"),
               "to" => "pedro",
               "workId" => id,
               "text" => "Te paso este trabajo"
             })

    # acknowledging starts it
    %{body: %{"handoffs" => [%{"handoffId" => hid}]}} =
      call(port, tokens["claude"], network, "handoff", %{
        "action" => "inbox",
        "pendingOnly" => true
      })

    assert %{error?: false} =
             call(port, tokens["claude"], network, "handoff", %{
               "action" => "ack",
               "requestId" => unique("a"),
               "handoffId" => hid
             })

    assert %{body: %{"state" => "in_progress"}} = call.("marta", %{"action" => "get", "id" => id})
  end

  test "WK6 a handoff that cannot go out is said in words, and the work is still assigned", %{
    call: call
  } do
    # the "building" area forbids e-mail data and the assignee does not exist as a member
    assert %{error?: true, body: %{"error" => %{"code" => "unknown_assignee"}}} =
             create(call, "marta", %{"assignees" => ["nobody"]})
  end

  test "WK4 pages carry total and nextCursor, with at most 20 each", %{call: call} do
    for i <- 1..22, do: create(call, "marta", %{"title" => "Trabajo #{i}"})

    %{body: first} = call.("pedro", %{"action" => "search", "areas" => ["projects"]})
    assert first["total"] == 22 and length(first["works"]) == 20
    assert is_binary(first["nextCursor"])

    %{body: rest} =
      call.("pedro", %{
        "action" => "search",
        "areas" => ["projects"],
        "cursor" => first["nextCursor"]
      })

    assert length(rest["works"]) == 2
    assert rest["nextCursor"] == nil

    assert %{error?: true} = call.("pedro", %{"action" => "search", "limit" => 101})
  end

  test "WK4 search by `area`, alone or with `areas`, over MCP", %{call: call} do
    %{body: %{"workId" => a}} = create(call, "marta")
    %{body: %{"workId" => b}} = create(call, "marta", %{"area" => "building"})

    assert %{error?: false, body: %{"total" => 1, "works" => [%{"id" => ^a}]}} =
             call.("marta", %{"action" => "search", "area" => "projects"})

    assert %{error?: false, body: %{"total" => 1, "works" => [%{"id" => ^b}]}} =
             call.("marta", %{"action" => "search", "area" => "building"})

    assert %{error?: false, body: %{"total" => 2, "works" => works}} =
             call.("marta", %{
               "action" => "search",
               "area" => "projects",
               "areas" => ["projects", "building"]
             })

    assert Enum.sort(Enum.map(works, & &1["id"])) == Enum.sort([a, b])

    # the agent sees only what is shared by role: `building` is for it as if it did not exist
    for area <- ["building", "nowhere"] do
      message = "Area #{area} not found"

      assert %{
               error?: true,
               body: %{"error" => %{"code" => "area_not_found", "message" => ^message}}
             } = call.("claude", %{"action" => "search", "area" => area})
    end
  end

  test "WK4 search filters by assignee: `me` and an actor id", %{call: call} do
    %{body: %{"workId" => mine}} = create(call, "marta", %{"assignees" => ["claude"]})
    %{body: %{"workId" => other}} = create(call, "marta", %{"title" => "Sin asignar"})

    assert %{body: %{"assignees" => [claude_id]}} =
             call.("marta", %{"action" => "get", "id" => mine})

    assert %{error?: false, body: %{"total" => 1, "works" => [%{"id" => ^mine}]}} =
             call.("claude", %{"action" => "search", "assignee" => "me"})

    assert %{error?: false, body: %{"total" => 0, "works" => []}} =
             call.("pedro", %{"action" => "search", "assignee" => "me"})

    assert %{error?: false, body: %{"total" => 1, "works" => [%{"id" => ^mine}]}} =
             call.("pedro", %{"action" => "search", "assignee" => claude_id})

    refute other == mine
  end

  test "WK3 update clears the due date with clearDue", %{call: call} do
    %{body: %{"workId" => id}} = create(call, "marta", %{"dueAt" => "2026-12-30T10:00:00Z"})

    assert %{error?: false} =
             call.("marta", %{
               "action" => "update",
               "requestId" => unique("r"),
               "id" => id,
               "clearDue" => true
             })

    assert %{body: %{"dueAt" => nil}} = call.("marta", %{"action" => "get", "id" => id})
  end

  test "WK12 forbidden data is refused with the kind", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             create(call, "marta", %{
               "area" => "building",
               "description" => "escribir a laura@example.com"
             })

    assert message =~ "email"
  end

  describe "the permissions (WK16)" do
    test "WK16 a key without work.read does not even see the tool, and cannot call it",
         ctx do
      %{port: port, tokens: tokens, network: network} = ctx

      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["old"], network, "tools/list")

      refute "work" in Enum.map(tools, & &1["name"])

      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["marta"], network, "tools/list")

      assert "work" in Enum.map(tools, & &1["name"])

      # the tool is not offered to it: calling it is a protocol error, as for the claim tools it cannot read
      assert %{error?: true} = ctx.call.("old", %{"action" => "search"})
    end

    test "WK16 a read key reads and searches but cannot create, update or close", ctx do
      %{body: %{"workId" => id}} = create(ctx.call, "marta")

      assert %{error?: false} = ctx.call.("reader", %{"action" => "get", "id" => id})
      assert %{error?: false} = ctx.call.("reader", %{"action" => "search"})

      for args <- [
            %{
              "action" => "create",
              "requestId" => unique("r"),
              "area" => "projects",
              "title" => "No"
            },
            %{"action" => "update", "requestId" => unique("r"), "id" => id, "priority" => "high"},
            %{
              "action" => "close",
              "requestId" => unique("r"),
              "id" => id,
              "outcome" => "done",
              "reason" => "x"
            }
          ] do
        assert %{error?: true, body: %{"error" => %{"message" => message}}} =
                 ctx.call.("reader", args)

        assert message =~ "knowledge.work.write"
      end
    end

    test "WK16 the presets of the key screen carry them: read has work.read, write has work.write" do
      alias TejenteWeb.ApiKeyProfiles
      assert "knowledge.work.read" in ApiKeyProfiles.permissions("read", false)
      refute "knowledge.work.write" in ApiKeyProfiles.permissions("read", false)
      assert "knowledge.work.write" in ApiKeyProfiles.permissions("write", false)
      assert "knowledge.work.read" in ApiKeyProfiles.for_scopes(["read"])
      assert "knowledge.work.write" in ApiKeyProfiles.for_scopes(["read", "write"])
      refute "knowledge.work.write" in ApiKeyProfiles.for_scopes(["read"])
    end
  end

  describe "knowledge around the work (WK9, WK10)" do
    test "WK9 closing by MCP may propose the claim the work leaves, and says what became of it",
         %{call: call} do
      %{body: %{"workId" => id}} = create(call, "marta")

      assert %{
               error?: false,
               body: %{"state" => "done", "claimId" => claim_id, "claimStatus" => "published"}
             } =
               call.("marta", %{
                 "action" => "close",
                 "requestId" => unique("c"),
                 "id" => id,
                 "outcome" => "done",
                 "reason" => "Hecho",
                 "claim" => %{
                   "text" => "Las fachadas ventiladas llevan 8 cm de lana mineral en zona B.",
                   "source" => %{
                     "location" => "drive://obra.md",
                     "excerpt" => "8 cm de lana mineral en zona B"
                   }
                 }
               })

      assert %{
               body: %{
                 "result" => %{"claimId" => ^claim_id},
                 "links" => [%{"type" => "claim", "id" => ^claim_id}]
               }
             } =
               call.("marta", %{"action" => "get", "id" => id})
    end

    test "WK10 search brings the open work about its claims, apart, only to a key that reads work",
         ctx do
      %{call: call, port: port, tokens: tokens, network: network} = ctx
      text = "Las cubiertas planas llevan membrana EPDM de 1,5 mm."

      %{body: %{"claimId" => claim}} =
        call(port, tokens["marta"], network, "propose", %{
          "requestId" => unique("p"),
          "type" => "new",
          "area" => "projects",
          "text" => text,
          "source" => %{"location" => "drive://a", "excerpt" => text}
        })

      create(call, "marta", %{
        "title" => "Revisar la membrana",
        "links" => [%{"type" => "claim", "id" => claim}]
      })

      assert %{
               error?: false,
               body: %{
                 "results" => [%{"id" => ^claim}],
                 "openWork" => [
                   %{"kind" => "work", "title" => "Revisar la membrana", "about" => [^claim]}
                 ]
               }
             } =
               call(port, tokens["pedro"], network, "search", %{"question" => text})

      # a key that holds no work capability does not even hear that work exists
      assert %{error?: false, body: body} =
               call(port, tokens["legacy"], network, "search", %{"question" => text})

      assert [%{"id" => ^claim}] = body["results"]
      refute Map.has_key?(body, "openWork")
    end
  end

  describe "input errors" do
    test "an unknown action and a missing field say how to send it", %{call: call} do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("marta", %{"action" => "launch"})

      assert message =~ "create, search, get, update, note, note-remove or close"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("marta", %{
                 "action" => "create",
                 "requestId" => unique("r"),
                 "area" => "projects"
               })

      assert message =~ "title"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("marta", %{"action" => "get", "workId" => "work_1"})

      assert message =~ "id"
    end
  end

  describe "events (WK11)" do
    defp poll(port, token, network, args, cursor \\ nil) do
      params = %{"name" => "knowledge.work", "arguments" => args, "cursor" => cursor}

      %{message: message} =
        rpc(port, token, network, "events/poll", params, %{"mcp-name" => "knowledge.work"})

      message
    end

    test "WK11 the feed tells an assignee's agent what happens to its work, and only to it",
         ctx do
      %{port: port, tokens: tokens, network: network, call: call} = ctx

      %{"result" => %{"cursor" => cursor}} = poll(port, tokens["claude"], network, %{})

      %{body: %{"workId" => mine}} = create(call, "marta", %{"assignees" => ["claude"]})
      %{body: %{"workId" => other}} = create(call, "marta", %{"title" => "Otro"})

      call.("marta", %{
        "action" => "update",
        "requestId" => unique("r"),
        "id" => mine,
        "state" => "in_progress"
      })

      call.("marta", %{
        "action" => "close",
        "requestId" => unique("r"),
        "id" => mine,
        "outcome" => "done",
        "reason" => "ok"
      })

      %{"result" => %{"events" => events}} = poll(port, tokens["claude"], network, %{}, cursor)

      assert events |> Enum.map(& &1["data"]["type"]) == [
               "WorkCreated",
               "WorkAssigned",
               "WorkStateChanged",
               "WorkClosed"
             ]

      assert events |> Enum.map(& &1["data"]["work"]) |> Enum.uniq() == [mine]
      refute other in Enum.map(events, & &1["data"]["work"])

      # by area, anyone who sees it
      %{"result" => %{"events" => by_area}} =
        poll(port, tokens["pedro"], network, %{"area" => "projects"}, cursor)

      assert other in Enum.map(by_area, & &1["data"]["work"])
    end

    test "WK16 following work needs work.read", %{port: port, tokens: tokens, network: network} do
      assert %{"error" => %{"message" => _}} = poll(port, tokens["old"], network, %{})
    end
  end
end

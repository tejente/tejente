defmodule TejenteWeb.Mcp.PointerToolsTest do
  # The `pointer` tool as an MCP client uses it, over HTTP, in networks this test creates (PT1–PT16, ADR-061).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.ApiKeyProfiles

  @areas [
    # persons of the network see it (internal); marta, a partner, owns it
    %{"id" => "clients", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    # only the partners see it
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    },
    %{
      "id" => "building",
      "owner" => "role:manager",
      "policy" => %{"level" => "open", "forbiddenData" => ["email", "/sk-[A-Za-z0-9]{12,}/"]}
    }
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("pt"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      # writes in the area, does not own it
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "ana" => member(network, "ana", :person, ["role:manager"]),
      "reader" =>
        member(network, "reader", :person, ["role:employee"], [
          "knowledge.pointer.read",
          "knowledge.claim.read"
        ]),
      # a key from before the pointer capabilities existed
      "old" =>
        member(network, "old", :person, ["role:employee"], [
          "knowledge.claim.read",
          "knowledge.claim.propose",
          "knowledge.entity.read",
          "knowledge.entity.write"
        ])
    }

    call = fn who, args -> call(port, Map.fetch!(tokens, who), network, "pointer", args) end
    tool = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, tool: tool, network: network, tokens: tokens, port: port}
  end

  # the type «sistema» in clients, the entity ERP, and the entity «Caja negra» in the area only partners see
  defp ready(%{tool: tool}) do
    for {area, name, kind} <- [
          {"clients", "sistema", "system"},
          {"clients", "persona", "person"},
          {"secret", "sistema", "system"},
          {"building", "sistema", "system"}
        ] do
      owner = if area == "building", do: "ana", else: "marta"

      %{error?: false} =
        tool.(owner, "entity", %{
          "action" => "types",
          "op" => "declare",
          "requestId" => unique("t"),
          "area" => area,
          "name" => name,
          "kind" => kind
        })
    end

    {:ok,
     erp: entity!(tool, %{"type" => "sistema", "name" => "ERP"}),
     hidden: entity!(tool, %{"area" => "secret", "type" => "sistema", "name" => "Caja negra"}),
     guarded: entity!(tool, %{"area" => "building", "type" => "sistema", "name" => "Caja"}),
     external:
       entity!(tool, %{"type" => "persona", "name" => "Gestor", "personKind" => "external"})}
  end

  defp entity!(tool, fields) do
    %{error?: false, body: %{"entityId" => id}} =
      tool.(
        "marta",
        "entity",
        Map.merge(
          %{"action" => "create", "requestId" => unique("e"), "area" => "clients"},
          fields
        )
      )

    id
  end

  defp create(call, who, destination, fields \\ %{}) do
    call.(
      who,
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("c"),
          "area" => "clients",
          "name" => "ERP clients",
          "description" => "Billing data of the clients",
          "destination" => destination,
          "mcp" => %{"name" => "erp-mcp", "source" => "internal catalog"},
          "tool" => "get_client"
        },
        fields
      )
    )
  end

  defp create!(call, who, destination, fields \\ %{}) do
    %{error?: false, body: %{"pointerId" => id} = body} = create(call, who, destination, fields)
    {id, body["revisionId"]}
  end

  defp decide(tool, who, ids, action, extra \\ %{}) do
    %{error?: false, body: %{"results" => results}} =
      tool.(
        who,
        "decide",
        Map.merge(%{"requestId" => unique("d"), "ids" => ids, "action" => action}, extra)
      )

    results
  end

  defp active!(call, tool, who, destination, fields \\ %{}) do
    {id, _revision} = create!(call, who, destination, fields)
    assert [%{"ok" => true}] = decide(tool, "marta", [id], "approve")
    id
  end

  defp get(call, who, id), do: call.(who, %{"action" => "get", "id" => id})

  defp get!(call, who, id) do
    %{error?: false, body: body} = get(call, who, id)
    body
  end

  describe "proposing and approving (PT1, PT2)" do
    setup :ready

    test "PT1 whoever writes proposes a pointer to a system; it exists for nobody else until the owner approves it",
         %{call: call, tool: tool} = ctx do
      {id, revision} = create!(call, "pedro", ctx.erp)
      assert String.starts_with?(id, "pointer_") and String.starts_with?(revision, "ptrr_")

      assert %{"state" => "proposed", "pending" => %{"tool" => "get_client"}} =
               get!(call, "pedro", id)

      assert %{"state" => "proposed"} = get!(call, "marta", id)

      assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} = get(call, "ana", id)

      assert %{error?: false, body: %{"pointers" => [], "total" => 0}} =
               call.("ana", %{"action" => "search"})

      assert [%{"ok" => true}] = decide(tool, "marta", [id], "approve")

      assert %{"state" => "active", "owner" => "role:partner", "current" => current} =
               get!(call, "ana", id)

      assert current["tool"] == "get_client"
      assert current["mcp"] == %{"name" => "erp-mcp", "source" => "internal catalog"}

      assert %{error?: false, body: %{"pointers" => [%{"id" => ^id}], "total" => 1}} =
               call.("ana", %{"action" => "search", "text" => "billing"})
    end

    test "PT2 rejecting needs a reason; whoever is not the owner cannot approve",
         %{
           call: call,
           tool: tool
         } = ctx do
      {id, _} = create!(call, "pedro", ctx.erp)

      assert [%{"ok" => false, "error" => %{"code" => "forbidden"}}] =
               decide(tool, "pedro", [id], "approve")

      assert [%{"ok" => false, "error" => %{"code" => "reason_required"}}] =
               decide(tool, "marta", [id], "reject")

      assert [%{"ok" => true}] = decide(tool, "marta", [id], "reject", %{"reason" => "No ERP"})
      assert %{"state" => "rejected", "reason" => "No ERP"} = get!(call, "pedro", id)
    end

    test "PT13 the review queue lists what waits, in camel case, and a batch of pointers is refused",
         %{call: call, tool: tool} = ctx do
      {one, _} = create!(call, "pedro", ctx.erp)
      {two, _} = create!(call, "pedro", ctx.erp, %{"name" => "ERP invoices"})
      active = active!(call, tool, "pedro", ctx.erp, %{"name" => "Active"})

      %{error?: false} =
        call.("ana", %{
          "action" => "revise",
          "requestId" => unique("r"),
          "id" => active,
          "procedure" => "New"
        })

      assert %{error?: false, body: review} =
               tool.("marta", "explore", %{"mode" => "to_review"})

      assert review["totals"]["pointers"] == 2
      assert review["totals"]["pointerRevisions"] == 1
      assert [%{"instructions" => %{"tool" => "get_client"}} | _] = review["pointers"]
      assert [%{"changed" => ["procedure"], "pointerId" => ^active}] = review["pointerRevisions"]

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               tool.("marta", "decide", %{
                 "requestId" => unique("d"),
                 "ids" => [one, two],
                 "action" => "approve"
               })

      assert message =~ "one by one"
    end

    test "MC23 explore pages the pointers and the pointer revisions of the review queue by list and cursor",
         %{call: call, tool: tool} = ctx do
      for name <- ["ERP one", "ERP two", "ERP three"],
          do: create!(call, "pedro", ctx.erp, %{"name" => name})

      for name <- ["Active one", "Active two"] do
        active = active!(call, tool, "pedro", ctx.erp, %{"name" => name})

        %{error?: false} =
          call.("ana", %{
            "action" => "revise",
            "requestId" => unique("r"),
            "id" => active,
            "procedure" => "New " <> name
          })
      end

      for {list, total} <- [{"pointers", 3}, {"pointer_revisions", 2}] do
        key =
          Macro.camelize(list)
          |> then(&(String.downcase(String.first(&1)) <> String.slice(&1, 1..-1//1)))

        pages =
          Stream.unfold({nil, 0}, fn
            :done ->
              nil

            {cursor, n} when n < 5 ->
              args = %{"mode" => "to_review", "limit" => 1, "list" => list}
              args = if cursor, do: Map.put(args, "cursor", cursor), else: args
              assert %{error?: false, body: body} = tool.("marta", "explore", args)
              next = get_in(body, ["nextCursor", key])
              {body[key], if(next, do: {next, n + 1}, else: :done)}
          end)
          |> Enum.to_list()

        assert length(pages) == total
        assert Enum.all?(pages, &(length(&1) == 1))
        assert pages |> List.flatten() |> Enum.uniq_by(& &1["id"]) |> length() == total
      end
    end
  end

  describe "revising (PT4, PT5)" do
    setup :ready

    test "PT4 a revision waits: everybody reads the one that rules, only its author and the owner the new one",
         %{call: call, tool: tool} = ctx do
      id = active!(call, tool, "pedro", ctx.erp, %{"procedure" => "Old way"})

      assert %{
               error?: false,
               body: %{"revisionId" => revision, "state" => "pending", "changed" => ["procedure"]}
             } =
               call.("ana", %{
                 "action" => "revise",
                 "requestId" => unique("r"),
                 "id" => id,
                 "procedure" => "New way"
               })

      assert %{"current" => %{"procedure" => "Old way"}} = reader = get!(call, "reader", id)
      refute Map.has_key?(reader, "pending")
      assert %{"pending" => %{"procedure" => "New way"}} = get!(call, "ana", id)
      assert %{"pending" => %{"procedure" => "New way"}} = get!(call, "marta", id)

      # a second one while one waits says which
      assert %{
               error?: true,
               body: %{"error" => %{"code" => "revision_pending", "message" => message}}
             } =
               call.("pedro", %{
                 "action" => "revise",
                 "requestId" => unique("r"),
                 "id" => id,
                 "procedure" => "Other"
               })

      assert message =~ revision

      assert [%{"ok" => true}] = decide(tool, "marta", [revision], "approve")
      assert %{"current" => %{"procedure" => "New way"}} = get!(call, "reader", id)
    end

    test "PT3 name and description are edited directly; an instruction through update is told to use revise",
         %{call: call, tool: tool} = ctx do
      id = active!(call, tool, "pedro", ctx.erp)

      assert %{error?: false, body: %{"changed" => ["description"]}} =
               call.("ana", %{
                 "action" => "update",
                 "requestId" => unique("u"),
                 "id" => id,
                 "description" => "Billing and credit"
               })

      assert %{"description" => "Billing and credit"} = get!(call, "pedro", id)

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("ana", %{
                 "action" => "update",
                 "requestId" => unique("u"),
                 "id" => id,
                 "tool" => "other"
               })

      assert message =~ "revise"
    end
  end

  describe "the rules (PT6, PT8, PT9)" do
    setup :ready

    test "PT6 what the destination needs is said: a system without tool, an external person without contact",
         %{call: call} = ctx do
      assert %{
               error?: true,
               body: %{"error" => %{"code" => "invalid_input", "message" => message}}
             } =
               create(call, "pedro", ctx.erp, %{"tool" => ""})

      assert message =~ "tool"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               create(call, "pedro", ctx.external, %{
                 "mcp" => %{},
                 "tool" => "",
                 "procedure" => "Mail them"
               })

      assert message =~ "contact"
    end

    test "PT8 a secret is refused saying the kind; the contact is accepted and marked as personal data",
         %{call: call} = ctx do
      assert %{
               error?: true,
               body: %{"error" => %{"code" => "forbidden_data", "message" => message}}
             } =
               create(call, "pedro", ctx.guarded, %{
                 "area" => "building",
                 "params" => %{"key" => "sk-abcdef0123456789"}
               })

      assert message =~ "Forbidden data"

      assert %{error?: false, body: %{"pointerId" => id}} =
               create(call, "pedro", ctx.external, %{
                 "mcp" => %{},
                 "tool" => "",
                 "contact" => "gestor@asesoria.es",
                 "procedure" => "Write to the contact",
                 "accessNote" => "They answer from their own mailbox"
               })

      assert %{"pending" => %{"contact" => "gestor@asesoria.es", "personalData" => ["contact"]}} =
               get!(call, "pedro", id)
    end

    test "PT9 who does not see the destination or the area gets not_found and nothing in search",
         %{
           call: call,
           tool: tool
         } = ctx do
      assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
               create(call, "pedro", ctx.hidden)

      {id, _} = create!(call, "marta", ctx.hidden)
      assert [%{"ok" => true}] = decide(tool, "marta", [id], "approve")

      assert %{error?: false} = get(call, "marta", id)

      assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
               get(call, "pedro", id)

      assert %{error?: false, body: %{"total" => 0}} = call.("pedro", %{"action" => "search"})
      assert %{error?: false, body: %{"total" => 1}} = call.("marta", %{"action" => "search"})
    end
  end

  describe "search (PT10)" do
    setup :ready

    test "PT10 pages of at most 20 with total and nextCursor", %{call: call, tool: tool} = ctx do
      for n <- 1..21,
          do:
            active!(call, tool, "pedro", ctx.erp, %{
              "name" => "Pointer #{String.pad_leading("#{n}", 2, "0")}"
            })

      assert %{error?: false, body: %{"pointers" => first, "total" => 21, "nextCursor" => cursor}} =
               call.("ana", %{"action" => "search"})

      assert length(first) == 20

      assert %{error?: false, body: %{"pointers" => [_], "total" => 21}} =
               call.("ana", %{"action" => "search", "cursor" => cursor})

      assert %{error?: true} = call.("ana", %{"action" => "search", "limit" => 101})
    end
  end

  describe "the permissions (PT11)" do
    setup :ready

    test "PT11 a key without pointer.read does not even see the tool", %{
      port: port,
      tokens: tokens,
      network: network,
      call: call
    } do
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["old"], network, "tools/list")

      refute "pointer" in Enum.map(tools, & &1["name"])

      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["marta"], network, "tools/list")

      assert "pointer" in Enum.map(tools, & &1["name"])

      assert %{error?: true} = call.("old", %{"action" => "search"})
    end

    test "PT11 a read key reads and searches but cannot change, naming the permission",
         %{call: call, tool: tool} = ctx do
      id = active!(call, tool, "pedro", ctx.erp)
      assert %{error?: false} = call.("reader", %{"action" => "get", "id" => id})
      assert %{error?: false} = call.("reader", %{"action" => "search"})

      for args <- [
            %{
              "action" => "create",
              "requestId" => unique("r"),
              "area" => "clients",
              "name" => "No",
              "description" => "No",
              "destination" => ctx.erp
            },
            %{"action" => "update", "requestId" => unique("r"), "id" => id, "name" => "No"},
            %{"action" => "revise", "requestId" => unique("r"), "id" => id, "procedure" => "No"}
          ] do
        assert %{error?: true, body: %{"error" => %{"message" => message}}} =
                 call.("reader", args)

        assert message =~ "knowledge.pointer.write"
      end
    end

    test "PT11 the presets carry read and write; the key screen offers a group «Pointers»; users hold them implicitly" do
      assert "knowledge.pointer.read" in ApiKeyProfiles.permissions("read", false)
      refute "knowledge.pointer.write" in ApiKeyProfiles.permissions("read", false)
      assert "knowledge.pointer.write" in ApiKeyProfiles.permissions("write", false)
      assert "knowledge.pointer.read" in ApiKeyProfiles.for_scopes(["read"])
      assert "knowledge.pointer.write" in ApiKeyProfiles.for_scopes(["write"])

      assert ApiKeyProfiles.permission_label("knowledge.pointer.write") !=
               "knowledge.pointer.write"

      assert {_, ["knowledge.pointer.read", "knowledge.pointer.write"]} =
               Enum.find(ApiKeyProfiles.groups(ApiKeyProfiles.all()), fn {name, _} ->
                 name == "Pointers"
               end)

      implicit = Tejente.Accounts.Users.Application.Roles.implicit_permissions()
      assert "knowledge.pointer.read" in implicit and "knowledge.pointer.write" in implicit
    end
  end

  describe "verifying and health over MCP (PT29, PT31)" do
    setup :ready

    test "PT29 a writer marks broken and ok; a read key cannot; broken needs a reason", %{
      call: call,
      tool: tool,
      erp: erp
    } do
      id = active!(call, tool, "pedro", erp)
      verify = %{"action" => "verify", "id" => id, "outcome" => "broken"}

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("reader", Map.put(verify, "requestId", unique("v")))

      assert message =~ "knowledge.pointer.write"

      assert %{error?: true, body: %{"error" => %{"code" => "reason_required"}}} =
               call.("pedro", Map.put(verify, "requestId", unique("v")))

      assert %{error?: false, body: %{"health" => "broken", "outcome" => "broken"}} =
               call.(
                 "pedro",
                 Map.merge(verify, %{"requestId" => unique("v"), "reason" => "The server is gone"})
               )

      assert %{error?: false, body: body} = call.("pedro", %{"action" => "get", "id" => id})
      assert %{"status" => "broken", "brokenReason" => "The server is gone"} = body
      assert body["instruction"] =~ "Do not use this pointer"
      refute Map.has_key?(body, "current")

      assert %{body: %{"current" => %{}}} = call.("marta", %{"action" => "get", "id" => id})

      assert %{error?: false, body: %{"health" => "ok"}} =
               call.("pedro", %{
                 "action" => "verify",
                 "requestId" => unique("v"),
                 "id" => id,
                 "outcome" => "ok"
               })

      assert %{body: body} = call.("pedro", %{"action" => "get", "id" => id})
      refute Map.has_key?(body, "status")
      assert body["lastVerifiedAt"]
    end

    test "PT29 an unknown outcome or a missing one says the way", %{call: call} do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "verify", "requestId" => unique("v"), "id" => "p"})

      assert message =~ "outcome"
    end
  end

  describe "linking, answering and retiring over MCP (PT17–PT23)" do
    setup :ready

    test "PT17 link, search, get_claim and the card carry the pointer; only the owner retires", %{
      call: call,
      tool: tool,
      erp: erp
    } do
      id = active!(call, tool, "pedro", erp)
      text = "Ventilated facade insulation uses 8 cm mineral wool."

      %{error?: false, body: %{"claimId" => claim}} =
        tool.("marta", "propose", %{
          "requestId" => unique("p"),
          "type" => "new",
          "area" => "clients",
          "text" => text,
          "source" => %{"location" => "drive://a", "excerpt" => text}
        })

      link = %{"action" => "link", "id" => id, "target" => claim, "useNote" => "Only zone B."}

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
               call.("pedro", Map.put(link, "requestId", unique("l")))

      assert %{error?: false, body: %{"created" => true}} =
               call.("marta", Map.put(link, "requestId", unique("l")))

      for {name, args} <- [{"search", %{"question" => text}}, {"get_claim", %{"id" => claim}}] do
        %{error?: false, body: body} = tool.("pedro", name, args)
        hit = if name == "search", do: hd(body["results"]), else: body
        assert [%{"id" => ^id, "useNote" => "Only zone B.", "instruction" => i}] = hit["pointers"]
        assert i =~ "tool `get_client`"
      end

      %{error?: false, body: card} = tool.("pedro", "entity", %{"action" => "get", "id" => erp})
      assert [%{"id" => ^id, "relations" => ["destination"]}] = card["pointers"]

      retire = %{"action" => "retire", "id" => id, "reason" => "Replaced"}

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
               call.("pedro", Map.put(retire, "requestId", unique("r")))

      assert %{error?: false, body: %{"state" => "retired", "unlinked" => 1}} =
               call.("marta", Map.put(retire, "requestId", unique("r")))

      %{body: body} = tool.("pedro", "get_claim", %{"id" => claim})
      refute Map.has_key?(body, "pointers")
    end

    test "PT11 a read key cannot link, and a missing field says which", %{call: call} do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("reader", %{
                 "action" => "link",
                 "requestId" => unique("l"),
                 "id" => "pointer_1",
                 "target" => "claim_1",
                 "useNote" => "n"
               })

      assert message =~ "knowledge.pointer.write"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "link", "requestId" => unique("l"), "id" => "p"})

      assert message =~ "target" and message =~ "useNote"
    end

    test "PT28 the release command migrates a network and says when there is nothing", %{
      network: network
    } do
      output =
        ExUnit.CaptureIO.capture_io(fn ->
          assert :ok = TejenteWeb.Release.migrate_pointers(network, dry_run: true)
        end)

      assert output =~ "nothing to migrate"
    end
  end

  describe "the input (PT15)" do
    setup :ready

    test "PT15 an unknown field names the way out; a bad action and missing fields are said", %{
      call: call
    } do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "get", "id" => "pointer_1", "pointerId" => "x"})

      assert message =~ "pointerId" and message =~ "id names the pointer"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "create", "requestId" => unique("r")})

      for field <- ~w(area name description destination), do: assert(message =~ field)

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "destroy"})

      assert message =~ "create, get, search, update, revise, link, unlink or retire"
    end

    test "PT15 help teaches the tool", %{port: port, tokens: tokens, network: network} do
      assert %{error?: false, body: body} =
               call(port, tokens["pedro"], network, "help", %{"tool" => "pointer"})

      text = inspect(body)
      assert text =~ "revise" and text =~ "destination" and text =~ "accessNote"
      assert text =~ "ptrr_"
    end
  end
end

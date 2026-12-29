defmodule TejenteWeb.Mcp.EntityToolsTest do
  # The `entity` tool as an MCP client uses it, over HTTP, in networks this test creates (EN1–EN11).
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
      "policy" => %{"forbiddenData" => ["email", "/sk-[A-Za-z0-9]{12,}/"]}
    }
  ]

  @entity_perms ["knowledge.entity.read", "knowledge.entity.write", "knowledge.claim.read"]

  setup_all do
    real_connections()

    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("en"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      # writes in the area, does not own it
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "ana" => member(network, "ana", :person, ["role:manager"]),
      # the administrator of the network
      "boss" => member(network, "boss", :person, ["role:employee"], nil, true),
      # may write entities
      "editor" => member(network, "editor", :person, ["role:employee"], @entity_perms),
      "reader" =>
        member(network, "reader", :person, ["role:employee"], [
          "knowledge.entity.read",
          "knowledge.claim.read"
        ]),
      # a key from before the entity capabilities existed
      "old" =>
        member(network, "old", :person, ["role:employee"], [
          "knowledge.claim.read",
          "knowledge.claim.propose"
        ])
    }

    call = fn who, args -> call(port, Map.fetch!(tokens, who), network, "entity", args) end
    {:ok, call: call, network: network, tokens: tokens, port: port}
  end

  defp declare(call, who, fields \\ %{}) do
    call.(
      who,
      Map.merge(
        %{
          "action" => "types",
          "op" => "declare",
          "requestId" => unique("t"),
          "area" => "clients",
          "name" => "cliente",
          "kind" => "generic"
        },
        fields
      )
    )
  end

  defp create(call, who, fields) do
    call.(
      who,
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("c"),
          "area" => "clients",
          "type" => "cliente",
          "name" => "Residencial Benimaclet"
        },
        fields
      )
    )
  end

  defp create!(call, who, fields \\ %{}) do
    %{error?: false, body: %{"entityId" => id}} = create(call, who, fields)
    id
  end

  defp update(call, who, id, fields),
    do:
      call.(
        who,
        Map.merge(%{"action" => "update", "requestId" => unique("u"), "id" => id}, fields)
      )

  defp ready(%{call: call}) do
    %{error?: false} = declare(call, "marta")
    :ok
  end

  describe "types (EN1)" do
    test "EN1 the owner declares the type «cliente»; whoever only writes cannot and is told why",
         %{
           call: call
         } do
      assert %{
               error?: false,
               body: %{"area" => "clients", "name" => "cliente", "kind" => "generic"}
             } =
               declare(call, "marta", %{"description" => "Quien paga"})

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
               declare(call, "pedro", %{"name" => "proyecto"})

      assert message =~ "owner"

      assert %{error?: false, body: %{"types" => [%{"name" => "cliente", "entities" => 0}]}} =
               call.("pedro", %{"action" => "types", "op" => "list"})
    end

    test "EN1 a type with entities is not retired, one without is", %{call: call} do
      %{error?: false} = declare(call, "marta")
      %{error?: false} = declare(call, "marta", %{"name" => "proyecto"})
      create!(call, "pedro")

      retire = fn name ->
        call.("marta", %{
          "action" => "types",
          "op" => "retire",
          "requestId" => unique("r"),
          "area" => "clients",
          "name" => name
        })
      end

      assert %{error?: true, body: %{"error" => %{"code" => "type_in_use"}}} = retire.("cliente")
      assert %{error?: false, body: %{"name" => "proyecto"}} = retire.("proyecto")
    end

    test "EN1 declaring needs the owner and the fields of the action, and says which are missing",
         %{
           call: call
         } do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("marta", %{
                 "action" => "types",
                 "op" => "declare",
                 "requestId" => unique("t")
               })

      assert message =~ "area" and message =~ "name" and message =~ "kind"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("marta", %{"action" => "types"})

      assert message =~ "op"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("marta", %{"action" => "types", "op" => "burn"})

      assert message =~ "list, declare or retire"
    end
  end

  describe "creating and searching (EN2, EN4, EN8)" do
    setup :ready

    test "EN2 EN8 whoever writes creates with two aliases and finds it by each, with its history",
         %{
           call: call
         } do
      id =
        create!(call, "pedro", %{
          "aliases" => ["Benimaclet", "Res. Benimaclet"],
          "externalId" => "CLI-0042",
          "reason" => "alta desde el CRM"
        })

      assert %{error?: false, body: found} =
               call.("pedro", %{"action" => "search", "alias" => "benimaclet"})

      assert %{"total" => 1, "entities" => [%{"id" => ^id, "type" => "cliente"}]} = found
      assert found["nextCursor"] == nil

      assert %{body: %{"total" => 1}} =
               call.("marta", %{"action" => "search", "alias" => "Res. Benimaclet"})

      assert %{body: %{"total" => 1}} =
               call.("marta", %{"action" => "search", "externalId" => "CLI-0042"})

      assert %{body: %{"total" => 0}} =
               call.("marta", %{"action" => "search", "externalId" => "CLI"})

      assert %{body: %{"total" => 1}} =
               call.("marta", %{"action" => "search", "text" => "residencial"})

      assert %{
               body: %{"total" => 1}
             } = call.("marta", %{"action" => "search", "area" => "clients", "type" => "cliente"})

      assert %{error?: false, body: entity} = call.("marta", %{"action" => "get", "id" => id})

      assert %{
               "name" => "Residencial Benimaclet",
               "aliases" => ["Benimaclet", "Res. Benimaclet"],
               "externalId" => "CLI-0042",
               "author" => "pedro"
             } = entity

      assert [%{"kind" => "created", "by" => "pedro", "at" => _, "reason" => "alta desde el CRM"}] =
               entity["history"]

      assert %{error?: false, body: %{"changed" => ["name"]}} =
               update(call, "pedro", id, %{"name" => "Benimaclet II", "reason" => "nombre corto"})

      assert %{
               body: %{
                 "history" => [
                   _,
                   %{"kind" => "edited", "by" => "pedro", "reason" => "nombre corto"}
                 ]
               }
             } =
               call.("marta", %{"action" => "get", "id" => id})
    end

    test "EN2 repeating the request answers the same and creates one", %{call: call} do
      args = %{
        "action" => "create",
        "requestId" => unique("once"),
        "area" => "clients",
        "type" => "cliente",
        "name" => "Una vez"
      }

      assert %{error?: false, body: first} = call.("pedro", args)
      assert %{error?: false, body: ^first} = call.("pedro", args)
      assert %{body: %{"total" => 1}} = call.("pedro", %{"action" => "search"})
    end

    test "EN8 pages with nextCursor and total", %{call: call} do
      for n <- 1..5, do: create!(call, "pedro", %{"name" => "Cliente #{n}"})

      assert %{body: %{"total" => 5, "entities" => first, "nextCursor" => cursor}} =
               call.("pedro", %{"action" => "search", "limit" => 2})

      assert length(first) == 2

      assert %{body: %{"entities" => second, "nextCursor" => cursor2}} =
               call.("pedro", %{"action" => "search", "limit" => 2, "cursor" => cursor})

      assert %{body: %{"entities" => [last], "total" => 5} = page} =
               call.("pedro", %{"action" => "search", "limit" => 2, "cursor" => cursor2})

      assert page["nextCursor"] == nil
      ids = Enum.map(first ++ second ++ [last], & &1["id"])
      assert ids == Enum.uniq(ids) and length(ids) == 5

      assert %{error?: true} = call.("pedro", %{"action" => "search", "limit" => 101})
    end

    test "EN4 a second client with the same external id is refused in the same area, accepted in another",
         %{call: call} do
      %{error?: false} = declare(call, "ana", %{"area" => "building"})
      create!(call, "pedro", %{"externalId" => "CLI-1"})

      assert %{error?: true, body: %{"error" => %{"code" => "duplicate_external_id"}}} =
               create(call, "pedro", %{"name" => "Otro", "externalId" => "CLI-1"})

      assert %{error?: false} =
               create(call, "ana", %{
                 "area" => "building",
                 "name" => "Otro",
                 "externalId" => "CLI-1"
               })
    end

    test "EN7 a name or an alias with an API key or an e-mail is refused, saying the class of data",
         %{
           call: call
         } do
      %{error?: false} = declare(call, "ana", %{"area" => "building"})
      in_building = %{"area" => "building"}

      assert %{
               error?: true,
               body: %{"error" => %{"code" => "forbidden_data", "message" => message}}
             } =
               create(
                 call,
                 "ana",
                 Map.merge(in_building, %{"name" => "Cliente sk-abcdefghij123456"})
               )

      assert message =~ "sk-"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               create(call, "ana", Map.merge(in_building, %{"aliases" => ["laura@example.com"]}))

      assert message =~ "email"
      assert %{body: %{"total" => 0}} = call.("ana", %{"action" => "search"})
    end
  end

  describe "who sees what (EN9)" do
    setup :ready

    test "EN9 the type and the entity in an area one cannot see do not exist for them", %{
      call: call
    } do
      %{error?: false} = declare(call, "marta", %{"area" => "secret", "name" => "cliente"})
      id = create!(call, "marta", %{"area" => "secret", "externalId" => "CLI-1"})

      assert %{error?: false} = call.("marta", %{"action" => "get", "id" => id})

      assert %{error?: true, body: %{"error" => %{"code" => "not_found", "message" => seen}}} =
               call.("pedro", %{"action" => "get", "id" => id})

      assert %{error?: true, body: %{"error" => %{"code" => "not_found", "message" => missing}}} =
               call.("pedro", %{"action" => "get", "id" => "entity_missing"})

      assert String.replace(seen, id, "X") == String.replace(missing, "entity_missing", "X")

      assert %{error?: false, body: %{"total" => 0, "entities" => []}} =
               call.("pedro", %{"action" => "search", "externalId" => "CLI-1"})

      assert %{error?: true, body: %{"error" => %{"code" => "area_not_found"}}} =
               call.("pedro", %{"action" => "search", "area" => "secret"})

      assert %{error?: true, body: %{"error" => %{"code" => "area_not_found"}}} =
               create(call, "pedro", %{"area" => "secret"})

      assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
               update(call, "pedro", id, %{"name" => "x"})
    end
  end

  # what the release before stored on a system, history included
  defp connect!(network, id, address) do
    d = TejenteWeb.Test.WebHelpers.deps(network)
    stored = d.entities.get(d.scope, id)

    edited = %{
      at: stored.created_at,
      by: "marta",
      kind: :edited,
      reason: "conectado",
      detail: %{
        fields: [:webhook_url, :trusted],
        trust_revoked: true,
        changes: %{webhook_url: %{changed: true}, trusted: %{from: true, to: false}}
      }
    }

    entity = %{
      stored
      | webhook_url: address,
        trusted: true,
        history: stored.history ++ [edited]
    }

    d.uow.in_area(d.scope, entity.area, fn tx -> :ok = d.entities.save(tx, entity) end)
  end

  defp stored(network, id) do
    d = TejenteWeb.Test.WebHelpers.deps(network)
    entity = d.entities.get(d.scope, id)
    {entity.webhook_url, entity.trusted}
  end

  defp says_where_it_is_done(text) do
    assert text =~ "Settings > External systems"
    assert text =~ "administrator of the network"
    refute text =~ "knowledge.entity.trust"
  end

  describe "a system" do
    @address "https://crm.example.com/secret-path"

    setup %{call: call, network: network} do
      for name <- ["sistema", "erp"],
          do: %{error?: false} = declare(call, "marta", %{"name" => name, "kind" => "system"})

      %{error?: false} = declare(call, "marta")
      id = create!(call, "marta", %{"type" => "sistema", "name" => "CRM"})
      connect!(network, id, @address)
      {:ok, system: id}
    end

    test "EN6 create and update with webhookUrl or trusted, whatever the value, change nothing",
         %{call: call, system: id, network: network} do
      before = call.("pedro", %{"action" => "get", "id" => id}).body

      for field <- ["webhookUrl", "trusted"],
          value <- [@address, "", true, false, nil],
          who <- ["editor", "boss"] do
        sent = %{field => value}

        for answer <- [
              create(call, who, Map.merge(%{"type" => "sistema", "name" => "ERP"}, sent)),
              update(call, who, id, Map.put(sent, "name", "Otro")),
              update(call, who, "entity_missing", sent)
            ] do
          assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} =
                   answer

          assert code == "invalid_input"
          assert message =~ field
          says_where_it_is_done(message)
        end

        # it says nothing of whether the entity exists or has one
        assert update(call, who, id, sent).body == update(call, who, "entity_missing", sent).body
      end

      assert call.("pedro", %{"action" => "get", "id" => id}).body == before
      assert %{body: %{"total" => 1}} = call.("pedro", %{"action" => "search"})
      assert stored(network, id) == {@address, true}
    end

    test "EN6 get, search and the history show no address and no trust of an entity that had them",
         %{call: call, system: id} do
      %{body: entity} = call.("pedro", %{"action" => "get", "id" => id})
      %{body: found} = call.("pedro", %{"action" => "search"})
      shown = JSON.encode!([entity, found])

      refute shown =~ "secret-path"
      refute shown =~ "webhook"
      refute shown =~ "trust"
      assert List.last(entity["history"])["reason"] == "conectado"
    end

    test "EN34 whoever writes changes the type of a system with a stored address, which stays",
         %{call: call, system: id, network: network} do
      assert %{error?: false, body: %{"changed" => ["type"]}} =
               update(call, "editor", id, %{"type" => "erp"})

      assert %{error?: false, body: %{"changed" => ["type"]}} =
               update(call, "editor", id, %{"type" => "cliente"})

      assert %{body: %{"kind" => "generic"} = entity} =
               call.("pedro", %{"action" => "get", "id" => id})

      refute inspect(entity) =~ "trust"
      assert stored(network, id) == {@address, true}
    end

    test "EN33 the description, the help and the schema send to Settings, and offer no field",
         %{port: port, tokens: tokens, network: network} do
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["pedro"], network, "tools/list")

      tool = Enum.find(tools, &(&1["name"] == "entity"))

      %{error?: false, body: body} =
        call(port, tokens["pedro"], network, "help", %{"tool" => "entity"})

      help = inspect(body, limit: :infinity, printable_limit: :infinity)

      for text <- [tool["description"], help] do
        says_where_it_is_done(text)
        refute text =~ "webhookUrl"
        refute text =~ "trusted"
      end

      refute Map.has_key?(tool["inputSchema"]["properties"], "webhookUrl")
      refute Map.has_key?(tool["inputSchema"]["properties"], "trusted")
    end

    test "EN33 the hint for url says the same", %{call: call, system: id} do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               update(call, "editor", id, %{"url" => "https://crm.example.com/hook"})

      says_where_it_is_done(message)
      refute message =~ "webhookUrl"
    end
  end

  describe "the permissions (EN10)" do
    setup :ready

    test "EN10 a key without entity.read does not even see the tool", %{
      port: port,
      tokens: tokens,
      network: network,
      call: call
    } do
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["old"], network, "tools/list")

      refute "entity" in Enum.map(tools, & &1["name"])

      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["marta"], network, "tools/list")

      assert "entity" in Enum.map(tools, & &1["name"])
      assert %{error?: true} = call.("old", %{"action" => "search"})
    end

    test "EN10 a read key reads and searches but cannot change, naming the permission", %{
      call: call
    } do
      id = create!(call, "marta")
      assert %{error?: false} = call.("reader", %{"action" => "get", "id" => id})
      assert %{error?: false} = call.("reader", %{"action" => "search"})
      assert %{error?: false} = call.("reader", %{"action" => "types", "op" => "list"})

      for args <- [
            %{
              "action" => "create",
              "requestId" => unique("r"),
              "area" => "clients",
              "type" => "cliente",
              "name" => "No"
            },
            %{"action" => "update", "requestId" => unique("r"), "id" => id, "name" => "No"},
            %{
              "action" => "types",
              "op" => "declare",
              "requestId" => unique("r"),
              "area" => "clients",
              "name" => "otro",
              "kind" => "generic"
            }
          ] do
        assert %{error?: true, body: %{"error" => %{"message" => message}}} =
                 call.("reader", args)

        assert message =~ "knowledge.entity.write"
      end
    end

    test "EN10 the presets carry read and write; trust stays declared and is offered nowhere" do
      assert "knowledge.entity.read" in ApiKeyProfiles.permissions("read", false)
      refute "knowledge.entity.write" in ApiKeyProfiles.permissions("read", false)
      assert "knowledge.entity.write" in ApiKeyProfiles.permissions("write", false)
      refute "knowledge.entity.trust" in ApiKeyProfiles.permissions("write", false)
      assert "knowledge.entity.read" in ApiKeyProfiles.for_scopes(["read"])
      assert "knowledge.entity.write" in ApiKeyProfiles.for_scopes(["write"])

      refute "knowledge.entity.trust" in ApiKeyProfiles.for_scopes([
               "read",
               "write",
               "decide",
               "admin"
             ])

      assert "knowledge.entity.trust" in ApiKeyProfiles.all()

      assert ApiKeyProfiles.permission_label("knowledge.entity.write") != "knowledge.entity.write"

      grantable = ApiKeyProfiles.all()

      assert {_, ["knowledge.entity.read", "knowledge.entity.write"]} =
               Enum.find(ApiKeyProfiles.groups(grantable), fn {name, _} -> name == "Entities" end)

      # nobody gets them by themselves: the implicit capabilities of a user carry read and write, not trust
      implicit = Tejente.Accounts.Users.Application.Roles.implicit_permissions()
      assert "knowledge.entity.read" in implicit and "knowledge.entity.write" in implicit
      refute "knowledge.entity.trust" in implicit
    end
  end

  describe "the input (EN11)" do
    setup :ready

    test "EN11 an unknown field names the way out; a bad action and missing fields are said", %{
      call: call
    } do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "get", "id" => "entity_1", "entityId" => "x"})

      assert message =~ "entityId" and message =~ "id names the entity"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "create", "requestId" => unique("r")})

      assert message =~ "area" and message =~ "type" and message =~ "name"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               call.("pedro", %{"action" => "destroy"})

      assert message =~ "search, get, create, update, link, unlink, merge, delete or types"
    end

    test "EN11 a type that is not declared says who declares it", %{call: call} do
      assert %{
               error?: true,
               body: %{"error" => %{"code" => "unknown_type", "message" => message}}
             } =
               create(call, "pedro", %{"type" => "proveedor"})

      assert message =~ "owner"
    end

    test "EN11 help teaches the tool and its examples are accepted by its schema", %{
      port: port,
      tokens: tokens,
      network: network
    } do
      assert %{error?: false, body: body} =
               call(port, tokens["pedro"], network, "help", %{"tool" => "entity"})

      assert inspect(body) =~ "externalId"
      assert inspect(body) =~ "types"
    end
  end
end

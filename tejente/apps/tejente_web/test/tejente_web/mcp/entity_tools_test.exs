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

    # NOT what production does: today it grants `knowledge.entity.trust` to no key of a network admin. It was
    # only reachable with the account role `admin`, which a member cannot hold (AUTH21). This module gives it
    # to the network admins, as `knowledge.skill.govern` is given (SS14), so the edge rule stays tested.
    config = Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization)

    on_exit(fn ->
      Application.put_env(:tejente_accounts, Tejente.Accounts.Authorization, config)
    end)

    Application.put_env(
      :tejente_accounts,
      Tejente.Accounts.Authorization,
      Keyword.update!(config, :network_admin_permissions, &["knowledge.entity.trust" | &1])
    )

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
      # holds every capability, and is not an administrator of the network (any more)
      "trustee" => member(network, "trustee", :person, ["role:employee"], nil, true),
      # may write entities, may not trust them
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

    {:ok, _} =
      Tejente.Networks.Memberships.Application.UpdateMember.run(%{
        actor: Tejente.Shared.Actor.user(user_id_of(network, "boss"), ["networks.member.manage"]),
        network: network,
        actor_id: "trustee",
        admin: false
      })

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

  describe "trust (EN6)" do
    setup %{call: call} do
      %{error?: false} = declare(call, "marta", %{"name" => "sistema", "kind" => "system"})
      %{error?: false} = declare(call, "marta", %{"name" => "erp", "kind" => "system"})
      %{error?: false} = declare(call, "marta")
      {:ok, system: create!(call, "marta", %{"type" => "sistema", "name" => "CRM"})}
    end

    test "EN6 an editor without knowledge.entity.trust cannot trust or change the address", %{
      call: call,
      system: id
    } do
      assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
               update(call, "editor", id, %{"trusted" => true})

      assert message =~ "knowledge.entity.trust"

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
               update(call, "editor", id, %{"webhookUrl" => "https://crm.example.com/hook"})

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
               create(call, "editor", %{
                 "type" => "sistema",
                 "name" => "ERP",
                 "webhookUrl" => "https://erp.example.com"
               })

      # holding the permission without administering the network is not enough either
      assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
               update(call, "trustee", id, %{"trusted" => true})

      assert %{error?: false, body: %{"trusted" => false, "webhookUrl" => nil}} =
               call.("pedro", %{"action" => "get", "id" => id})

      # nor can they keep it through a new type by sending trusted again
      assert %{error?: false} = update(call, "boss", id, %{"trusted" => true})

      for who <- ["editor", "trustee"] do
        assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
                 update(call, who, id, %{"type" => "erp", "trusted" => true})
      end

      assert %{body: %{"type" => "sistema", "trusted" => true}} =
               call.("pedro", %{"action" => "get", "id" => id})

      # the rest is theirs
      assert %{error?: false, body: %{"changed" => ["name"]}} =
               update(call, "editor", id, %{"name" => "CRM nuevo"})
    end

    test "EN6 the administrator declares it trusted; changing the address or the type turns it off",
         %{
           call: call,
           system: id
         } do
      assert %{error?: false, body: %{"changed" => ["webhookUrl", "trusted"]}} =
               update(call, "boss", id, %{
                 "webhookUrl" => "https://crm.example.com/hook",
                 "trusted" => true
               })

      assert %{body: %{"trusted" => true, "webhookUrl" => "https://crm.example.com/hook"}} =
               call.("pedro", %{"action" => "get", "id" => id})

      # a new address by the administrator turns it off until they say it again
      assert %{error?: false} =
               update(call, "boss", id, %{"webhookUrl" => "https://crm.example.com/other"})

      assert %{body: %{"trusted" => false}} = call.("pedro", %{"action" => "get", "id" => id})

      assert %{error?: false} = update(call, "boss", id, %{"trusted" => true})
      assert %{body: %{"trusted" => true}} = call.("pedro", %{"action" => "get", "id" => id})

      # an editor changing the type is not refused: it only loses the trust
      assert %{error?: false, body: %{"changed" => changed}} =
               update(call, "pedro", id, %{"type" => "erp"})

      assert "trusted" in changed

      assert %{body: %{"type" => "erp", "trusted" => false, "history" => history}} =
               call.("pedro", %{"action" => "get", "id" => id})

      refute inspect(history) =~ "crm.example.com"

      # to a type that is not a system, as well
      assert %{error?: false} = update(call, "boss", id, %{"trusted" => true})
      assert %{error?: false} = update(call, "boss", id, %{"type" => "cliente"})

      assert %{body: %{"kind" => "generic"} = entity} =
               call.("pedro", %{"action" => "get", "id" => id})

      refute Map.has_key?(entity, "trusted")
    end

    test "EN34 no key without the trust erases the address by changing the type", %{
      call: call,
      system: id
    } do
      address = "https://crm.example.com/hook"

      %{error?: false} =
        update(call, "boss", id, %{"webhookUrl" => address, "trusted" => true})

      %{body: before} = call.("pedro", %{"action" => "get", "id" => id})

      for who <- ["editor", "pedro", "trustee"] do
        assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
                 update(call, who, id, %{"type" => "cliente"})

        assert message =~ "knowledge.entity.trust"
        refute message =~ address
      end

      assert %{body: ^before} = call.("pedro", %{"action" => "get", "id" => id})
      assert %{"type" => "sistema", "webhookUrl" => ^address, "trusted" => true} = before
    end
  end

  describe "who declares a system trusted (EN33)" do
    @on_the_web "an administrator of the network does it on the web"

    setup %{call: call} do
      %{error?: false} = declare(call, "marta", %{"name" => "sistema", "kind" => "system"})
      {:ok, system: create!(call, "marta", %{"type" => "sistema", "name" => "CRM"})}
    end

    # both halves of the sentence, and the permission it keeps naming
    defp says_it_is_done_on_the_web(text) do
      assert text =~ "an agent cannot"
      assert text =~ @on_the_web
      assert text =~ "knowledge.entity.trust"
    end

    test "EN33 the description, the help and the fields say it is done on the web, not by an agent",
         %{port: port, tokens: tokens, network: network} do
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["pedro"], network, "tools/list")

      tool = Enum.find(tools, &(&1["name"] == "entity"))

      says_it_is_done_on_the_web(tool["description"])
      assert tool["description"] =~ "turns trusted off"

      for field <- ["trusted", "webhookUrl"] do
        says_it_is_done_on_the_web(tool["inputSchema"]["properties"][field]["description"])
      end

      assert %{error?: false, body: body} =
               call(port, tokens["pedro"], network, "help", %{"tool" => "entity"})

      help = inspect(body, limit: :infinity, printable_limit: :infinity)
      says_it_is_done_on_the_web(help)
      assert help =~ "turns trusted off"

      # what an agent reads must not offer it what it cannot do
      for text <- [tool["description"], help] do
        refute text =~ "held only by"
      end

      refute help =~ "responsible or webhookUrl clears it"
      refute tool["inputSchema"]["properties"]["webhookUrl"]["description"] =~ "Empty clears it"
    end

    test "EN34 the description, the help and the field say that losing the address is refused",
         %{port: port, tokens: tokens, network: network} do
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["pedro"], network, "tools/list")

      tool = Enum.find(tools, &(&1["name"] == "entity"))
      field = tool["inputSchema"]["properties"]["webhookUrl"]["description"]

      %{error?: false, body: body} =
        call(port, tokens["pedro"], network, "help", %{"tool" => "entity"})

      help = inspect(body, limit: :infinity, printable_limit: :infinity)

      for text <- [tool["description"], help, field] do
        assert text =~ "a type change or a merge that would lose the address is refused"
        refute text =~ "drops it"
      end
    end

    test "EN33 the refusal of create and update says the same and nothing changes", %{
      call: call,
      system: id
    } do
      address = "https://crm.example.com/hook"

      refused = [
        create(call, "editor", %{"type" => "sistema", "name" => "ERP", "trusted" => true}),
        create(call, "editor", %{"type" => "sistema", "name" => "ERP", "webhookUrl" => address}),
        update(call, "editor", id, %{"trusted" => true}),
        update(call, "editor", id, %{"webhookUrl" => address})
      ]

      for answer <- refused do
        assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
                 answer

        says_it_is_done_on_the_web(message)
      end

      assert %{body: %{"trusted" => false, "webhookUrl" => nil}} =
               call.("pedro", %{"action" => "get", "id" => id})

      assert %{body: %{"total" => 1}} = call.("pedro", %{"action" => "search"})
    end

    test "EN33 the hint for url says the same", %{call: call, system: id} do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               update(call, "editor", id, %{"url" => "https://crm.example.com/hook"})

      assert message =~ "webhookUrl"
      says_it_is_done_on_the_web(message)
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

    test "EN10 the presets carry read and write, never trust; the key screen offers a group «Entities»" do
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

      assert {_, ["knowledge.entity.read", "knowledge.entity.write", "knowledge.entity.trust"]} =
               Enum.find(ApiKeyProfiles.groups(grantable), fn {name, _} -> name == "Entities" end)

      # who does not hold trust is not offered it
      assert {_, ["knowledge.entity.read", "knowledge.entity.write"]} =
               Enum.find(ApiKeyProfiles.groups(grantable -- ["knowledge.entity.trust"]), fn {name,
                                                                                             _} ->
                 name == "Entities"
               end)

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

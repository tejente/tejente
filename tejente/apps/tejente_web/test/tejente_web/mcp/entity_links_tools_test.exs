defmodule TejenteWeb.Mcp.EntityLinksToolsTest do
  # Links, similar entities, merging and the notice of `search`, as an MCP client uses them (EN13–EN18, SPRINT-022).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Entities.Application.Update
  alias TejenteWeb.Test.WebHelpers

  @areas [
    %{"id" => "clients", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @question "¿Qué sabemos del cliente Hospital La Fe?"

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("el"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "boss" => member(network, "boss", :person, ["role:employee"], nil, true),
      # reads claims, and does not read entities
      "plain" =>
        member(network, "plain", :person, ["role:employee"], [
          "knowledge.claim.read",
          "knowledge.claim.propose",
          "knowledge.graph.link"
        ]),
      "reader" =>
        member(network, "reader", :person, ["role:employee"], [
          "knowledge.entity.read",
          "knowledge.claim.read"
        ])
    }

    call = fn who, tool, args -> call(port, Map.fetch!(tokens, who), network, tool, args) end

    %{error?: false} =
      call.("marta", "entity", %{
        "action" => "types",
        "op" => "declare",
        "requestId" => unique("t"),
        "area" => "clients",
        "name" => "cliente",
        "kind" => "generic"
      })

    %{error?: false} =
      call.("marta", "entity", %{
        "action" => "types",
        "op" => "declare",
        "requestId" => unique("t"),
        "area" => "clients",
        "name" => "project",
        "kind" => "generic"
      })

    {:ok, call: call, network: network}
  end

  defp entity(call, who, fields) do
    call.(
      who,
      "entity",
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("c"),
          "area" => "clients",
          "type" => "cliente",
          "name" => "Hospital La Fe"
        },
        fields
      )
    )
  end

  defp entity!(call, who, fields \\ %{}) do
    %{error?: false, body: %{"entityId" => id}} = entity(call, who, fields)
    id
  end

  defp claim!(call, who, text \\ @wool, area \\ "clients") do
    %{error?: false, body: %{"claimId" => id}} =
      call.(who, "propose", %{
        "requestId" => unique("p"),
        "type" => "new",
        "area" => area,
        "text" => text,
        "source" => %{"location" => "drive://minutes/1.pdf", "excerpt" => text}
      })

    id
  end

  defp act(call, who, action, fields),
    do: call.(who, "entity", Map.merge(%{"action" => action, "requestId" => unique("a")}, fields))

  describe "links (EN13, EN14)" do
    test "EN13 a claim hangs on an entity and shows in its card; once, and unlinked it goes", %{
      call: call
    } do
      id = entity!(call, "pedro")
      claim = claim!(call, "marta")

      assert %{error?: false, body: %{"entityId" => ^id, "type" => "claim", "created" => true}} =
               act(call, "pedro", "link", %{"id" => id, "target" => claim})

      assert %{body: %{"created" => false}} =
               act(call, "marta", "link", %{"id" => id, "target" => claim})

      assert %{
               error?: false,
               body: %{
                 "hanging" => %{"claims" => %{"total" => 1, "items" => [%{"id" => ^claim}]}}
               }
             } = call.("pedro", "entity", %{"action" => "get", "id" => id})

      assert %{body: %{"removed" => true}} =
               act(call, "pedro", "unlink", %{"id" => id, "target" => claim})

      assert %{body: %{"hanging" => %{"claims" => %{"total" => 0}}}} =
               call.("pedro", "entity", %{"action" => "get", "id" => id})
    end

    test "EN13 a target one cannot see is the same not_found as a missing one; the input says the way out",
         %{
           call: call
         } do
      id = entity!(call, "pedro")
      secret = claim!(call, "marta", "Margins of the supplier contract.", "secret")

      assert %{error?: true, body: %{"error" => %{"code" => "not_found", "message" => hidden}}} =
               act(call, "pedro", "link", %{"id" => id, "target" => secret})

      assert %{error?: true, body: %{"error" => %{"code" => "not_found", "message" => missing}}} =
               act(call, "pedro", "link", %{"id" => id, "target" => "claim_missing"})

      assert String.replace(hidden, secret, "X") == String.replace(missing, "claim_missing", "X")

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               act(call, "pedro", "link", %{"id" => id})

      assert message =~ "target"

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               act(call, "pedro", "link", %{"id" => id, "target" => "x", "claimId" => "y"})

      assert message =~ "claimId" and message =~ "target"
    end

    test "EN13 reading a card does not reveal a link to what the reader does not see", %{
      call: call
    } do
      id = entity!(call, "pedro")
      secret = claim!(call, "marta", "Margins of the supplier contract.", "secret")
      assert %{error?: false} = act(call, "marta", "link", %{"id" => id, "target" => secret})

      assert %{body: %{"hanging" => %{"claims" => %{"total" => 1}}}} =
               call.("marta", "entity", %{"action" => "get", "id" => id})

      assert %{error?: false, body: body} =
               call.("pedro", "entity", %{"action" => "get", "id" => id})

      assert body["hanging"]["claims"] == %{"total" => 0, "items" => []}
      refute JSON.encode!(body) =~ secret
    end

    test "EN13 a key that only reads cannot link, naming the permission", %{call: call} do
      id = entity!(call, "pedro")
      claim = claim!(call, "marta")

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               act(call, "reader", "link", %{"id" => id, "target" => claim})

      assert message =~ "knowledge.entity.write"
    end
  end

  describe "similar and dryRun (EN15)" do
    test "EN15 creating a near duplicate warns with similar; dryRun creates nothing", %{
      call: call
    } do
      existing = entity!(call, "pedro", %{"name" => "Hosp. La Fe"})

      assert %{
               error?: false,
               body: %{"status" => "dry_run_ok", "similar" => [%{"id" => ^existing}]}
             } =
               entity(call, "pedro", %{"name" => "Hospital La Fe", "dryRun" => true})

      assert %{body: %{"total" => 1}} = call.("pedro", "entity", %{"action" => "search"})

      assert %{
               error?: false,
               body: %{"entityId" => id, "similar" => [%{"id" => ^existing, "externalId" => nil}]}
             } =
               entity(call, "pedro", %{"name" => "Hospital La Fe"})

      assert id != existing
      assert %{body: %{"total" => 2}} = call.("pedro", "entity", %{"action" => "search"})
    end
  end

  describe "merge (EN16)" do
    test "EN16 the owner merges two duplicates: one card with both, and the absorbed id redirects",
         %{call: call} do
      into = entity!(call, "pedro", %{"name" => "Hospital La Fe", "aliases" => ["La Fe"]})
      from = entity!(call, "pedro", %{"name" => "Hosp. La Fe", "externalId" => "CLI-1"})
      claim = claim!(call, "marta")
      assert %{error?: false} = act(call, "pedro", "link", %{"id" => from, "target" => claim})

      assert %{
               error?: false,
               body: %{
                 "entityId" => ^into,
                 "absorbed" => ^from,
                 "linksAdded" => 1,
                 "aliasesAdded" => ["Hosp. La Fe"]
               }
             } =
               act(call, "marta", "merge", %{
                 "from" => from,
                 "into" => into,
                 "reason" => "Same client"
               })

      assert %{error?: false, body: card} =
               call.("pedro", "entity", %{"action" => "get", "id" => from})

      assert %{"id" => ^into, "redirectedFrom" => ^from, "externalId" => "CLI-1"} = card
      assert card["notice"] =~ into
      assert card["aliases"] == ["La Fe", "Hosp. La Fe"]
      assert %{"claims" => %{"total" => 1}} = card["hanging"]

      assert Enum.any?(
               card["history"],
               &(&1["kind"] == "merged" and &1["reason"] == "Same client")
             )

      assert %{error?: true, body: %{"error" => %{"code" => "entity_merged"}}} =
               act(call, "pedro", "update", %{"id" => from, "name" => "Otro"})
    end

    test "EN16 whoever neither owns the area nor administers the network cannot merge; the administrator can",
         %{
           call: call
         } do
      into = entity!(call, "pedro", %{"name" => "Uno"})
      from = entity!(call, "pedro", %{"name" => "Dos"})
      args = %{"from" => from, "into" => into, "reason" => "Same client"}

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
               act(call, "pedro", "merge", args)

      assert message =~ "owner" and message =~ "administrator"
      assert %{error?: false, body: %{"absorbed" => ^from}} = act(call, "boss", "merge", args)
    end

    test "EN34 the owner cannot lose the address of a system in a merge; settled first, it merges",
         %{
           call: call,
           network: network
         } do
      %{error?: false} =
        act(call, "marta", "types", %{
          "op" => "declare",
          "area" => "clients",
          "name" => "sistema",
          "kind" => "system"
        })

      into = entity!(call, "pedro", %{"type" => "sistema", "name" => "CRM"})
      from = entity!(call, "pedro", %{"type" => "sistema", "name" => "CRM viejo"})

      # what the administrator does on the web
      address = fn id, url ->
        {:ok, _} =
          Update.run(
            WebHelpers.deps(network),
            "boss",
            %{request_id: unique("u"), id: id, webhook_url: url},
            %{trust: true}
          )
      end

      address.(from, "https://crm.example.com/secret-path")
      args = %{"from" => from, "into" => into, "reason" => "Same system"}

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
               act(call, "marta", "merge", args)

      assert message =~ "knowledge.entity.trust" and message =~ "on the web"
      refute message =~ "secret-path"

      assert %{body: %{"id" => ^from, "webhookUrl" => "https://crm.example.com/secret-path"}} =
               call.("pedro", "entity", %{"action" => "get", "id" => from})

      address.(into, "https://crm.example.com/secret-path")
      assert %{error?: false, body: %{"absorbed" => ^from}} = act(call, "marta", "merge", args)
    end

    test "EN16 the reason and both ids are needed", %{call: call} do
      into = entity!(call, "pedro", %{"name" => "Uno"})

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               act(call, "marta", "merge", %{"into" => into})

      assert message =~ "from" and message =~ "reason"
    end
  end

  describe "external nodes of link (EN17)" do
    test "EN17 a node that is exactly one entity hangs the claim on it, says so, and a key without entity.write leaves it",
         %{
           call: call
         } do
      id =
        entity!(call, "pedro", %{
          "type" => "project",
          "name" => "Benimaclet",
          "externalId" => "PRJ-1"
        })

      claim = claim!(call, "marta")
      other = claim!(call, "marta", "Cladding must be fire rated class A2.")

      plain =
        call.("plain", "link", %{
          "requestId" => unique("l"),
          "from" => "project:prj-1",
          "to" => other,
          "type" => "applies"
        })

      assert %{error?: false, body: %{"created" => true} = body} = plain
      refute Map.has_key?(body, "entity")

      assert %{error?: false, body: %{"entity" => %{"id" => ^id, "linked" => true}}} =
               call.("pedro", "link", %{
                 "requestId" => unique("l"),
                 "from" => "project:prj-1",
                 "to" => claim,
                 "type" => "applies"
               })

      assert %{
               body: %{
                 "hanging" => %{"claims" => %{"total" => 1, "items" => [%{"id" => ^claim}]}}
               }
             } =
               call.("pedro", "entity", %{"action" => "get", "id" => id})
    end
  end

  describe "the notice of search (EN18)" do
    test "EN18 a question that names an entity brings it apart from results, for a key that reads entities",
         %{
           call: call
         } do
      id = entity!(call, "pedro", %{"aliases" => ["La Fe"]})
      claim = claim!(call, "marta")
      assert %{error?: false} = act(call, "pedro", "link", %{"id" => id, "target" => claim})

      assert %{error?: false, body: body} = call.("pedro", "search", %{"question" => @question})

      assert [
               %{
                 "id" => ^id,
                 "name" => "Hospital La Fe",
                 "type" => "cliente",
                 "area" => "clients",
                 "linked" => linked
               }
             ] =
               body["entities"]

      assert linked == %{"claims" => 1, "works" => 0, "gaps" => 0}
      assert body["entitiesGuidance"] =~ "entity"
      refute id in Enum.map(body["results"], & &1["id"])

      # a key that reads claims and not entities gets the search it always got
      assert %{error?: false, body: plain} = call.("plain", "search", %{"question" => @question})
      refute Map.has_key?(plain, "entities")
      assert plain["outcome"] == body["outcome"]
      assert plain["results"] == body["results"]

      assert %{error?: false, body: %{"entities" => [%{"id" => ^id}]}} =
               call.("reader", "search", %{"question" => @question})
    end

    test "EN18 help teaches link, unlink, merge, similar and the notice", %{call: call} do
      for action <- ~w(link unlink merge create) do
        assert %{error?: false, body: body} =
                 call.("pedro", "help", %{"tool" => "entity", "action" => action})

        assert inspect(body) =~ action
      end

      assert %{error?: false, body: body} =
               call.("pedro", "help", %{"tool" => "entity", "action" => "create"})

      assert inspect(body) =~ "dryRun"
      assert body["rules"] |> Enum.join(" ") =~ "similar"
      assert body["rules"] |> Enum.join(" ") =~ "entities apart from results"
    end
  end
end

defmodule TejenteWeb.Mcp.EntityCatalogDeleteToolsTest do
  # The catalog in `whoami` and `list_areas`, and `entity delete`, as an MCP client uses them (EN20–EN24, SPRINT-023).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [
    %{"id" => "clients", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    # only the partners see it: who is not one does not know that it has clients
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  @text "Benimaclet settles its invoices in 30 days and wants Tuesday deliveries."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("cd"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "boss" => member(network, "boss", :person, ["role:employee"], nil, true),
      # reads claims and the map of areas, and does not read entities
      "plain" =>
        member(network, "plain", :person, ["role:employee"], [
          "knowledge.claim.read",
          "knowledge.area.read"
        ])
    }

    call = fn who, tool, args -> call(port, Map.fetch!(tokens, who), network, tool, args) end

    for {area, name} <- [{"clients", "cliente"}, {"secret", "paciente"}] do
      %{error?: false} =
        call.("marta", "entity", %{
          "action" => "types",
          "op" => "declare",
          "requestId" => unique("t"),
          "area" => area,
          "name" => name,
          "kind" => "generic"
        })
    end

    {:ok, call: call}
  end

  defp act(call, who, action, fields),
    do: call.(who, "entity", Map.merge(%{"action" => action, "requestId" => unique("a")}, fields))

  defp entity!(call, who, fields \\ %{}) do
    %{error?: false, body: %{"entityId" => id}} =
      act(
        call,
        who,
        "create",
        Map.merge(
          %{"area" => "clients", "type" => "cliente", "name" => "Residencial Benimaclet"},
          fields
        )
      )

    id
  end

  defp claim!(call, who, text, area \\ "clients") do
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

  describe "the catalog (EN24)" do
    test "EN24 whoami lists, by area, the types and how many entities each has", %{call: call} do
      entity!(call, "pedro")
      entity!(call, "pedro", %{"name" => "Mislata"})

      assert %{
               error?: false,
               body: %{
                 "entities" => [
                   %{"area" => "clients", "types" => [%{"name" => "cliente", "entities" => 2}]}
                   | _
                 ]
               }
             } = call.("pedro", "whoami", %{})
    end

    test "EN24 whoever cannot see the area learns neither the type nor the entities; a partner does",
         %{
           call: call
         } do
      %{error?: false} =
        act(call, "marta", "create", %{
          "area" => "secret",
          "type" => "paciente",
          "name" => "Hidden Patient"
        })

      assert %{body: %{"entities" => visible}} = call.("pedro", "whoami", %{})
      assert Enum.map(visible, & &1["area"]) == ["clients"]
      refute inspect(call.("pedro", "whoami", %{})) =~ "paciente"
      refute inspect(call.("pedro", "list_areas", %{})) =~ "paciente"

      assert %{body: %{"entities" => both}} = call.("marta", "whoami", %{})
      assert Enum.map(both, & &1["area"]) == ["clients", "secret"]
      assert [%{"entities" => 1}] = Enum.find(both, &(&1["area"] == "secret"))["types"]
    end

    test "EN24 list_areas carries the types of each area, and nothing else changes", %{call: call} do
      entity!(call, "pedro")

      assert %{error?: false, body: %{"areas" => areas}} = call.("pedro", "list_areas", %{})
      clients = Enum.find(areas, &(&1["id"] == "clients"))

      assert [%{"name" => "cliente", "kind" => "generic", "entities" => 1}] =
               clients["entityTypes"]

      assert %{"id" => "clients", "level" => 0, "owner" => "role:partner", "counts" => _} =
               clients
    end

    test "EN24 a key that does not read entities is not told that they exist", %{call: call} do
      entity!(call, "pedro")
      assert %{error?: false, body: who} = call.("plain", "whoami", %{})
      refute Map.has_key?(who, "entities")
      assert %{error?: false, body: %{"areas" => areas}} = call.("plain", "list_areas", %{})
      refute Enum.any?(areas, &Map.has_key?(&1, "entityTypes"))
    end
  end

  describe "delete (EN20, EN22, EN23)" do
    test "EN20 whoever neither owns the area nor administers the network is told who can; the administrator deletes",
         %{call: call} do
      id = entity!(call, "pedro")

      assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
               act(call, "pedro", "delete", %{"id" => id, "reason" => "Request 12"})

      assert message =~ "owner" and message =~ "administrator"

      assert %{error?: false, body: %{"status" => "deleted", "entityId" => ^id}} =
               act(call, "boss", "delete", %{"id" => id, "reason" => "Request 12"})
    end

    test "EN20 the reason is needed, and an entity that is not seen does not exist", %{call: call} do
      id = entity!(call, "pedro")

      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               act(call, "marta", "delete", %{"id" => id})

      assert message =~ "reason"

      assert %{error?: true, body: %{"error" => %{"code" => "invalid_input"}}} =
               act(call, "marta", "delete", %{"id" => id, "reason" => "  "})

      secret =
        act(call, "marta", "create", %{
          "area" => "secret",
          "type" => "paciente",
          "name" => "Hidden"
        })

      %{body: %{"entityId" => hidden}} = secret

      assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
               act(call, "pedro", "delete", %{"id" => hidden, "reason" => "Request"})
    end

    test "EN22 the answer says what was deleted and what was unlinked; afterwards get answers gone",
         %{
           call: call
         } do
      id = entity!(call, "pedro", %{"aliases" => ["Benimaclet SL"], "externalId" => "CLI-0042"})
      other = entity!(call, "pedro", %{"name" => "Otro"})
      exclusive = claim!(call, "pedro", @text)
      shared = claim!(call, "pedro", "The zorbulon glossary term is shared by two clients.")

      for {entity, target} <- [{id, exclusive}, {id, shared}, {other, shared}],
          do: %{error?: false} = act(call, "pedro", "link", %{"id" => entity, "target" => target})

      assert %{
               error?: false,
               body: %{
                 "status" => "deleted",
                 "deleted" => %{"claims" => [^exclusive], "entity" => ^id},
                 "unlinked" => %{"claims" => [^shared], "works" => [], "gaps" => []},
                 "tombstone" => %{"type" => "cliente", "area" => "clients", "by" => _}
               }
             } = act(call, "marta", "delete", %{"id" => id, "reason" => "Request 12"})

      assert %{error?: true, body: %{"error" => %{"code" => "gone", "tombstone" => tombstone}}} =
               act(call, "pedro", "get", %{"id" => id})

      assert %{"id" => ^id, "reason" => "Request 12", "deleted" => %{"claims" => 1}} = tombstone
      refute inspect(tombstone) =~ "Benimaclet"

      # nothing of it is found: not by name, not by alias, not by identifier, not by the text of its claim
      for filter <- [
            %{"name" => "Residencial Benimaclet"},
            %{"alias" => "Benimaclet SL"},
            %{"externalId" => "CLI-0042"}
          ] do
        assert %{error?: false, body: %{"entities" => found}} =
                 act(call, "pedro", "search", filter)

        assert Enum.all?(found, &(&1["id"] != id))
      end

      assert %{error?: false, body: %{"results" => results}} =
               call.("pedro", "search", %{
                 "question" => "How soon does Benimaclet settle invoices?"
               })

      assert Enum.all?(results, &(&1["id"] != exclusive))
      refute inspect(results) =~ "Tuesday"

      # the shared claim stays, with the other entity
      assert %{
               error?: false,
               body: %{"hanging" => %{"claims" => %{"items" => [%{"id" => ^shared}]}}}
             } =
               act(call, "pedro", "get", %{"id" => other})
    end

    test "EN20 repeating the requestId answers the same", %{call: call} do
      id = entity!(call, "pedro")
      args = %{"requestId" => unique("same"), "id" => id, "reason" => "Request 12"}
      assert %{error?: false, body: first} = act(call, "marta", "delete", args)
      assert %{error?: false, body: ^first} = act(call, "marta", "delete", args)
    end
  end
end

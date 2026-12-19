defmodule TejenteWeb.Mcp.AdminRolesTest do
  # RO3, RO6: the catalog of roles as `member` and `role` see it: only catalog roles are given, and the errors say
  # how to add one.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @admin_permissions ~w(
    knowledge.area.read
    knowledge.claim.read
    networks.area.manage
    networks.member.manage
    networks.member.read
    networks.role.read
    networks.role.write
  )

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("rol"), areas())

    tokens = %{
      "admin" => member(network, "root", :person, [], @admin_permissions, true),
      "no_capability" => member(network, "root2", :person, [], ["knowledge.claim.read"], true),
      "not_admin" => member(network, "ana", :person, [], @admin_permissions, false),
      "target" => member(network, "luis", :person, [])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network}
  end

  defp members(call, args), do: call.("admin", "member", args)

  defp role(call, args),
    do: call.("admin", "role", Map.put_new(args, "requestId", unique("req")))

  test "RO6 member list returns the catalog of what can be given, as the role tool keeps it", %{
    call: call
  } do
    assert %{error?: false, body: %{"id" => "role:jefatura-de-obra"}} =
             role(call, %{"action" => "create", "name" => "Jefatura de obra"})

    assert %{error?: false} =
             role(call, %{
               "action" => "update",
               "id" => "role:jefatura-de-obra",
               "name" => "Jefa de obra"
             })

    assert %{error?: false, body: %{"catalog" => catalog}} = members(call, %{"action" => "list"})

    assert %{"name" => "Jefa de obra", "holders" => 0, "owned" => 0} =
             Enum.find(catalog, &(&1["id"] == "role:jefatura-de-obra"))

    # the roles of the reference areas were put in the catalog when the network was made
    assert Enum.any?(catalog, &(&1["id"] == "role:partner"))

    assert %{error?: false} =
             call.("admin", "role", %{
               "action" => "archive",
               "id" => "role:jefatura-de-obra",
               "reason" => "No longer used"
             })

    assert %{body: %{"catalog" => after_archive}} = members(call, %{"action" => "list"})
    refute Enum.any?(after_archive, &(&1["id"] == "role:jefatura-de-obra"))
  end

  test "RO3 a role outside the catalog is refused everywhere it is given, and the error says how to create it",
       %{call: call} do
    refused = fn result ->
      assert %{
               error?: true,
               body: %{"error" => %{"code" => "role_not_in_catalog", "message" => message}}
             } = result

      assert message =~ "role:ghost"
      assert message =~ "role action create"
    end

    refused.(
      members(call, %{
        "action" => "invite",
        "email" => "n@example.com",
        "actorId" => "nuria",
        "roles" => ["role:ghost"]
      })
    )

    refused.(
      members(call, %{"action" => "update", "actorId" => "luis", "roles" => ["role:ghost"]})
    )

    assign = %{"action" => "assign", "actorId" => "luis", "roles" => ["role:ghost"]}
    refused.(call.("admin", "role", assign))

    refused.(
      call.("admin", "manage_areas", %{"action" => "create", "id" => "d", "owner" => "role:ghost"})
    )

    role(call, %{"action" => "create", "name" => "Ghost"})
    assert %{error?: false} = call.("admin", "role", assign)
  end
end

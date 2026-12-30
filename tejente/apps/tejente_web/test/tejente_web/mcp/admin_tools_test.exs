defmodule TejenteWeb.Mcp.AdminToolsTest do
  # Network administration through MCP (ADR-035): the admin screens' use cases, as an agent key of an admin.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @admin_permissions ~w(
    knowledge.area.read
    knowledge.claim.read
    networks.area.manage
    networks.member.manage
    networks.member.read
  )

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("adm"), areas())

    seed_roles(
      network,
      ~w(role:writer role:editor role:other role:partner role:manager role:owner)
    )

    tokens = %{
      "admin" => member(network, "root", :person, ["role:owner"], @admin_permissions, true),
      "no_capability" =>
        member(network, "root2", :person, ["role:owner"], ["knowledge.claim.read"], true),
      "not_admin" => member(network, "ana", :person, [], @admin_permissions, false),
      "target" => member(network, "luis", :person, ["role:manager"])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network, port: port}
  end

  test "only an admin whose key carries the capability may administer", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("not_admin", "manage_areas", %{"action" => "list"})

    assert message =~ "not an admin"

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("no_capability", "manage_areas", %{"action" => "list"})

    assert message =~ "networks.area.manage"

    assert %{error?: true} = call.("not_admin", "member", %{"action" => "settings"})

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("no_capability", "member", %{"action" => "settings"})

    assert message =~ "networks.member.manage"
  end

  test "whoami says the key acts for a network admin", %{call: call} do
    assert %{error?: false, body: body} = call.("admin", "whoami", %{})
    assert body["admin"] == true

    assert %{body: %{"admin" => false}} = call.("not_admin", "whoami", %{})
  end

  test "MAN9 the area list says which roles exist and how many members hold each", %{call: call} do
    call.("admin", "manage_areas", %{
      "action" => "create",
      "id" => "drafts",
      "owner" => "role:writer",
      "steward" => "role:manager",
      "policy" => %{"delegations" => [%{"to" => "role:owner", "actions" => ["renew"]}]}
    })

    assert %{body: %{"roles" => roles}} = call.("admin", "manage_areas", %{"action" => "list"})
    by_role = Map.new(roles, &{&1["role"], Map.delete(&1, "role")})
    assert Enum.map(roles, & &1["role"]) == Enum.sort(Map.keys(by_role))

    # an owner nobody holds: its proposals have nobody to decide them
    assert %{"owned" => 1, "stewarded" => 0, "delegated" => 0, "holders" => 0} =
             by_role["role:writer"]

    assert %{"stewarded" => 1, "holders" => 1} = by_role["role:manager"]
    assert %{"delegated" => 1, "holders" => 2} = by_role["role:owner"]
  end

  test "CU10 manage_areas refuses an area limit above the maximum of the installation", %{
    call: call
  } do
    create = fn id, max ->
      call.("admin", "manage_areas", %{
        "action" => "create",
        "id" => id,
        "owner" => "role:writer",
        "policy" => %{"custody" => %{"maxBytes" => max}}
      })
    end

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_areas", "message" => message}}} =
             create.("drafts", 25_000_001)

    assert message =~ "25000000"
    assert message =~ "TEJENTE_CUSTODY_MAX_MB"

    assert %{error?: false} = create.("drafts", 25_000_000)

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_areas"}}} =
             call.("admin", "manage_areas", %{
               "action" => "update",
               "id" => "drafts",
               "policy" => %{"custody" => %{"maxBytes" => 100_000_000}}
             })

    assert %{error?: false} =
             call.("admin", "manage_areas", %{
               "action" => "update",
               "id" => "drafts",
               "policy" => %{"custody" => %{"maxBytes" => 1_000}}
             })
  end

  test "AR1 a new area id of more than 200 characters is refused, naming the limit", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "manage_areas", %{
               "action" => "create",
               "id" => String.duplicate("a", 201),
               "owner" => "role:writer"
             })

    assert message =~ "200"
  end

  test "MAN10 a bad owner says how a role is written", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"code" => "invalid_owner", "message" => message}}} =
             call.("admin", "manage_areas", %{
               "action" => "create",
               "id" => "drafts",
               "owner" => "admin"
             })

    assert message =~ "role:<slug>"
    assert message =~ "role:admin"
  end

  test "MAN11 an area's description is written by the admin and read by everyone", %{call: call} do
    note = "Store only what still matters in three months."

    assert %{body: %{"area" => %{"description" => ^note}}} =
             call.("admin", "manage_areas", %{
               "action" => "create",
               "id" => "drafts",
               "owner" => "role:writer",
               "description" => note
             })

    listed = call.("admin", "list_areas", %{}).body["areas"]
    assert %{"description" => ^note} = Enum.find(listed, &(&1["id"] == "drafts"))

    assert %{body: %{"areas" => areas}} = call.("admin", "manage_areas", %{"action" => "list"})
    assert Enum.find(areas, &(&1["id"] == "drafts"))["description"] == note

    # a blank one removes it
    assert %{body: %{"area" => area}} =
             call.("admin", "manage_areas", %{
               "action" => "update",
               "areaId" => "drafts",
               "description" => ""
             })

    assert area["description"] == nil

    refute call.("admin", "list_areas", %{}).body["areas"]
           |> Enum.find(&(&1["id"] == "drafts"))
           |> Map.has_key?("description")
  end

  test "MAN12 an area is named by areaId or id, the same when creating and changing it", %{
    call: call
  } do
    assert %{body: %{"area" => %{"id" => "drafts"}}} =
             call.("admin", "manage_areas", %{
               "action" => "create",
               "areaId" => "drafts",
               "owner" => "role:writer"
             })

    assert %{body: %{"area" => %{"description" => "Work in progress."}}} =
             call.("admin", "manage_areas", %{
               "action" => "update",
               "id" => "drafts",
               "description" => "Work in progress."
             })

    # neither, or two that disagree: the error names the field to send
    for args <- [%{}, %{"id" => "drafts", "areaId" => "projects"}] do
      assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} =
               call.("admin", "manage_areas", Map.put(args, "action", "update"))

      assert code == "invalid_area_id"
      assert message =~ "areaId"
    end

    assert %{body: %{"areaId" => "drafts", "status" => "retiring"}} =
             call.("admin", "manage_areas", %{
               "action" => "retire",
               "id" => "drafts",
               "confirm" => "drafts"
             })

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "role", %{"action" => "assign", "roles" => ["role:a"]})

    assert message =~ "actorId"
  end

  test "create, list, update and retire an area", %{call: call} do
    assert %{error?: false, body: %{"areas" => areas, "version" => version}} =
             call.("admin", "manage_areas", %{"action" => "list"})

    assert Enum.any?(areas, &(&1["id"] == "projects"))
    assert is_integer(version)

    created =
      call.(
        "admin",
        "manage_areas",
        %{
          "action" => "create",
          "id" => "projects-docs",
          "parent" => "projects",
          "owner" => "role:writer",
          "policy" => %{"level" => "reviewed", "ttl" => "P6M"}
        }
      )

    assert %{
             error?: false,
             body: %{"area" => %{"id" => "projects-docs", "owner" => "role:writer"}}
           } =
             created

    # the same id twice changes nothing
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "manage_areas", %{
               "action" => "create",
               "id" => "projects-docs",
               "owner" => "role:writer"
             })

    assert message =~ "already exists"

    %{body: %{"version" => version}} = call.("admin", "manage_areas", %{"action" => "list"})

    updated =
      call.("admin", "manage_areas", %{
        "action" => "update",
        "areaId" => "projects-docs",
        "owner" => "role:editor",
        "policy" => %{"ttl" => "P1Y"},
        "version" => version
      })

    # the patch is merged: level stays, ttl changes
    assert %{error?: false, body: %{"area" => area, "version" => next}} = updated
    assert area["owner"] == "role:editor"
    assert area["policy"]["level"] == "reviewed"
    assert area["policy"]["ttl"] == "P1Y"
    assert next == version + 1

    # a write with the version it already used loses cleanly
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "manage_areas", %{
               "action" => "update",
               "areaId" => "projects-docs",
               "owner" => "role:other",
               "version" => version
             })

    assert message =~ "changed since"

    # retiring needs the id typed again
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "manage_areas", %{
               "action" => "retire",
               "areaId" => "projects-docs"
             })

    assert message =~ "confirm"

    assert %{error?: false, body: %{"status" => "retiring", "areaId" => "projects-docs"}} =
             call.("admin", "manage_areas", %{
               "action" => "retire",
               "areaId" => "projects-docs",
               "confirm" => "projects-docs"
             })
  end

  test "the settings version comes from the list, not from the caller", %{call: call} do
    %{body: %{"version" => version}} = call.("admin", "manage_areas", %{"action" => "list"})

    assert %{error?: false, body: %{"version" => next}} =
             call.("admin", "manage_areas", %{
               "action" => "update",
               "areaId" => "projects",
               "policy" => %{"level" => "reviewed"}
             })

    assert next == version + 1
  end

  test "members: list, invite, update, revoke and remove", %{call: call} do
    assert %{error?: false, body: %{"members" => members, "invitations" => invitations}} =
             call.("admin", "member", %{"action" => "list"})

    assert Enum.any?(members, &(&1["actorId"] == "root" and &1["admin"] == true))
    assert invitations == []

    invited =
      call.("admin", "member", %{
        "action" => "invite",
        "email" => "nueva@example.com",
        "actorId" => "nueva",
        "kind" => "person",
        "roles" => ["role:writer"]
      })

    assert %{error?: false, body: body} = invited
    assert body["invitation"]["actorId"] == "nueva"
    assert body["link"] =~ "/invitations/"
    refute Map.has_key?(body["invitation"], "tokenHash")
    assert body["mail"] in ["sent", "unavailable", "failed"]

    %{body: %{"invitations" => [invitation | _]}} =
      call.("admin", "member", %{"action" => "list"})

    assert invitation["actorId"] == "nueva"
    assert invitation["state"] == "pending"

    assert %{error?: false, body: %{"invitationId" => _, "status" => "revoked"}} =
             call.("admin", "member", %{
               "action" => "revoke_invitation",
               "invitationId" => invitation["id"]
             })

    assert %{error?: false, body: %{"actorId" => "luis", "roles" => ["role:editor"]}} =
             call.("admin", "member", %{
               "action" => "update",
               "actorId" => "luis",
               "roles" => ["role:editor"]
             })

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "member", %{"action" => "remove", "actorId" => "luis"})

    assert message =~ "confirm"

    assert %{error?: false, body: %{"removed" => true}} =
             call.("admin", "member", %{
               "action" => "remove",
               "actorId" => "luis",
               "confirm" => "luis"
             })

    %{body: %{"members" => members}} = call.("admin", "member", %{"action" => "list"})
    refute Enum.any?(members, &(&1["actorId"] == "luis"))
  end

  test "grant_role and revoke_role add or take away roles without replacing the list", %{
    call: call
  } do
    assert %{
             error?: false,
             body: %{"actorId" => "luis", "roles" => ["role:manager", "role:writer"]}
           } =
             call.("admin", "role", %{
               "action" => "assign",
               "actorId" => "luis",
               "roles" => ["role:writer"]
             })

    # granting one it already has changes nothing
    assert %{error?: false, body: %{"roles" => ["role:manager", "role:writer"]}} =
             call.("admin", "role", %{
               "action" => "assign",
               "actorId" => "luis",
               "roles" => ["role:writer"]
             })

    assert %{error?: false, body: %{"roles" => ["role:writer"]}} =
             call.("admin", "role", %{
               "action" => "unassign",
               "actorId" => "luis",
               "roles" => ["role:manager"]
             })

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "role", %{
               "action" => "assign",
               "actorId" => "luis",
               "roles" => []
             })

    assert message =~ "roles"

    # the full replacement is still there for a screen or a script that wants it
    assert %{error?: false, body: %{"roles" => ["role:partner"]}} =
             call.("admin", "member", %{
               "action" => "update",
               "actorId" => "luis",
               "roles" => ["role:partner"]
             })
  end

  test "the network never loses its last admin", %{call: call} do
    # root2 is an admin without the capability; take the flag away with root, then keep root.
    assert %{error?: false, body: %{"admin" => false}} =
             call.("admin", "member", %{
               "action" => "update",
               "actorId" => "root2",
               "admin" => false
             })

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "member", %{
               "action" => "update",
               "actorId" => "root",
               "admin" => false
             })

    assert message =~ "at least one admin"

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("admin", "member", %{
               "action" => "remove",
               "actorId" => "root",
               "confirm" => "root"
             })

    assert message =~ "at least one admin"
  end

  test "a suspended network can be read but not configured", %{port: port} do
    alias Tejente.Networks.Networks.Application.{CreateNetwork, SuspendNetwork}
    alias Tejente.Shared.Actor

    other = unique("susp")

    {:ok, _} =
      CreateNetwork.run(%{
        actor: Actor.system(),
        id: other,
        name: other,
        settings: %{areas: areas()}
      })

    token = member(other, "susp-admin", :person, ["role:owner"], @admin_permissions, true)
    {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: other})

    assert %{error?: false} = call(port, token, other, "manage_areas", %{"action" => "list"})

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call(port, token, other, "manage_areas", %{
               "action" => "create",
               "id" => "cualquiera",
               "owner" => "role:owner"
             })

    assert message =~ "suspended"
  end
end

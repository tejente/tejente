defmodule TejenteWeb.Mcp.RoleToolsTest do
  # RP7-RP10: the `role` tool, on a network of simulation made by the test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.ApiKeyProfiles

  @admin ~w(
    knowledge.area.read
    knowledge.claim.read
    knowledge.claim.propose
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
    network =
      create_network(unique("roles"), [
        %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
        %{"id" => "finance", "owner" => "role:partner", "policy" => %{"level" => "open"}},
        %{"id" => "people", "owner" => "role:partner", "policy" => %{"level" => "open"}}
      ])

    tokens = %{
      "admin" => member(network, "root", :person, [], @admin, true),
      "not_admin" => member(network, "ana", :person, [], @admin, false),
      # a key as they were made before: everything but the role permissions
      "old_key" =>
        member(network, "root2", :person, [], ApiKeyProfiles.permissions("write", true), true),
      "reader_key" => member(network, "root3", :person, [], ~w(networks.role.read), true),
      "partner" => member(network, "pat", :person, ["role:partner"]),
      "target" => member(network, "luis", :person, [])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network, port: port, tokens: tokens}
  end

  defp role(call, args, who \\ "admin"), do: call.(who, "role", args)

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  defp create(call, extra),
    do:
      role(
        call,
        Map.merge(
          %{"action" => "create", "requestId" => unique("req"), "name" => "Auditor"},
          extra
        )
      )

  # the areas luis sees, after the admin restricted all of them to who has a cell
  defp restrict(call) do
    ok(
      role(call, %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => "role:external-collaborator",
        "set" =>
          for(
            area <- ~w(projects finance people),
            do: %{"area" => area, "visibility" => "discoverable"}
          )
      })
    )
  end

  # the areas `who` reads: since SPRINT-032 a `discoverable` area it cannot read is listed as a door
  # (`visibility: "discoverable"`, DS7), which is not a read
  defp seen(call, who),
    do:
      call.(who, "list_areas", %{})
      |> ok()
      |> Map.fetch!("areas")
      |> Enum.reject(&(&1["visibility"] == "discoverable"))
      |> Enum.map(& &1["id"])
      |> Enum.sort()

  test "RP7 create from reader with a matrix; get returns it and list counts the people", %{
    call: call
  } do
    restrict(call)

    card =
      ok(
        create(call, %{
          "template" => "reader",
          "description" => "Reads two areas",
          "matrix" => [
            %{"area" => "projects", "level" => "read"},
            %{"area" => "finance", "level" => "read"}
          ]
        })
      )

    assert %{"id" => "role:auditor", "state" => "active", "template" => "reader"} = card
    assert seen(call, "target") == []

    ok(
      call.("admin", "role", %{
        "action" => "assign",
        "actorId" => "luis",
        "roles" => ["role:auditor"]
      })
    )

    got = ok(role(call, %{"action" => "get", "id" => "role:auditor"}))
    assert [%{"actorId" => "luis"}] = got["holders"]
    assert got["ownerOf"] == []

    assert for(e <- got["matrix"], e["level"], do: {e["area"], e["level"]}) ==
             [{"projects", "read"}, {"finance", "read"}]

    assert %{"visibility" => "discoverable", "everyPersonReads" => false} =
             Enum.find(got["matrix"], &(&1["area"] == "people"))

    listed = ok(role(call, %{"action" => "list"}))

    assert %{"people" => 1, "areas" => 2} =
             Enum.find(listed["roles"], &(&1["id"] == "role:auditor"))

    # the person sees the areas with a cell and no other one
    assert seen(call, "target") == ["finance", "projects"]

    # what has no cell does not exist for them
    publish = fn area, text ->
      ok(
        call.("partner", "propose", %{
          "requestId" => unique("req"),
          "type" => "new",
          "area" => area,
          "text" => text,
          "source" => %{"location" => "drive://seed", "excerpt" => text}
        })
      )["claimId"]
    end

    hidden = publish.("people", "Holidays are asked two weeks ahead.")
    shown = publish.("projects", "Every project has a site diary.")

    assert {"not_found", _} = refused(call.("target", "get_claim", %{"id" => hidden}))
    assert ok(call.("target", "get_claim", %{"id" => shown}))

    assert {"role_in_use", message} =
             refused(
               role(call, %{"action" => "archive", "id" => "role:auditor", "reason" => "x"})
             )

    assert message =~ "luis"
  end

  test "RP7 list pages with limit, nextCursor and total, and filters by state", %{call: call} do
    first = ok(role(call, %{"action" => "list", "limit" => 2}))
    assert %{"total" => total, "nextCursor" => cursor} = first
    assert length(first["roles"]) == 2

    rest = ok(role(call, %{"action" => "list", "cursor" => cursor}))
    assert length(rest["roles"]) == total - 2
    refute Map.has_key?(rest, "nextCursor")

    assert {"invalid_input", "limit must be between 1 and 100"} =
             refused(role(call, %{"action" => "list", "limit" => 500}))

    assert %{"total" => 0} = ok(role(call, %{"action" => "list", "state" => "archived"}))
  end

  test "RP8 a free role is archived: listed as such, readable and not grantable", %{call: call} do
    ok(create(call, %{}))

    card =
      ok(role(call, %{"action" => "archive", "id" => "role:auditor", "reason" => "done with it"}))

    assert %{"state" => "archived", "archivedAt" => at} = card
    assert is_binary(at)

    assert %{"total" => 1, "roles" => [%{"id" => "role:auditor"}]} =
             ok(role(call, %{"action" => "list", "state" => "archived"}))

    assert [%{"action" => "archived", "reason" => "done with it", "actorId" => "root"} | _] =
             ok(role(call, %{"action" => "get", "id" => "role:auditor"}))["history"]

    assert {"role_archived", _} =
             refused(
               call.("admin", "role", %{
                 "action" => "assign",
                 "actorId" => "luis",
                 "roles" => ["role:auditor"]
               })
             )

    # member list keeps offering only what can be given
    catalog = ok(call.("admin", "member", %{"action" => "list"}))["catalog"]
    refute Enum.any?(catalog, &(&1["id"] == "role:auditor"))

    assert {"role_in_use", _} =
             refused(
               role(call, %{"action" => "archive", "id" => "role:partner", "reason" => "x"})
             )
  end

  test "RP9 only the admin writes, and a key made before does not have the role tool", %{
    call: call,
    network: network,
    port: port,
    tokens: tokens
  } do
    for args <- [
          %{"action" => "create", "requestId" => unique("req"), "name" => "X"},
          %{"action" => "update", "requestId" => unique("req"), "id" => "role:partner"},
          %{"action" => "archive", "id" => "role:partner", "reason" => "x"},
          %{"action" => "get", "id" => "role:partner"}
        ] do
      assert {"forbidden", _} = refused(role(call, args, "not_admin"))
    end

    # reading does not let it write
    assert %{"total" => _} = ok(role(call, %{"action" => "list"}, "reader_key"))

    assert {"forbidden", message} =
             refused(
               role(
                 call,
                 %{"action" => "create", "requestId" => unique("req"), "name" => "X"},
                 "reader_key"
               )
             )

    assert message =~ "networks.role.write"

    # a key made before the tool existed does not even see it
    assert %{error?: true} = role(call, %{"action" => "list"}, "old_key")

    tools = fn who ->
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens[who], network, "tools/list")

      Enum.map(tools, & &1["name"])
    end

    assert "role" in tools.("admin")
    refute "role" in tools.("old_key")
  end

  test "RP10 a repeated requestId writes once, and errors name the field", %{call: call} do
    args = %{"action" => "create", "requestId" => unique("req"), "name" => "Auditor"}
    ok(role(call, args))
    assert %{"id" => "role:auditor", "history" => [_]} = ok(role(call, args))

    assert {"invalid_matrix", message} =
             refused(
               create(call, %{
                 "name" => "Otro",
                 "matrix" => [%{"area" => "ghost", "level" => "read"}]
               })
             )

    assert message =~ "ghost" and message =~ "manage_areas"

    assert {"invalid_matrix", message} =
             refused(
               role(call, %{
                 "action" => "update",
                 "requestId" => unique("req"),
                 "id" => "role:partner",
                 "unset" => [%{"area" => "projects"}]
               })
             )

    assert message =~ "manage_areas"

    assert {"invalid_input", message} =
             refused(create(call, %{"matrix" => [%{"area" => "projects", "level" => "admin"}]}))

    assert message =~ "level"

    assert {"invalid_input", message} = refused(role(call, %{"action" => "get"}))
    assert message =~ "id"

    assert {"not_found", _} = refused(role(call, %{"action" => "get", "id" => "role:nobody"}))
  end

  test "RP7 help explains the tool and member points at it", %{call: call} do
    assert ok(call.("admin", "help", %{"tool" => "role"})) |> JSON.encode!() =~ "archive"

    assert ok(call.("admin", "help", %{"tool" => "member"})) |> JSON.encode!() =~ "role assign"
  end
end

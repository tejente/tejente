defmodule TejenteWeb.Mcp.RoleAcceptanceTest do
  # SPRINT-031: acceptance of the complete roles work (work_55df40b2-…), in a network of simulation
  # made by this test, never the network of Laura. The eight steps are walked in one integration test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  defmodule ControlledClock do
    @moduledoc false
    @behaviour Tejente.Shared.Clock
    @key {__MODULE__, :now}

    @impl true
    def utc_now, do: :persistent_term.get(@key)

    def set(%DateTime{microsecond: {usec, _}} = now),
      do: :persistent_term.put(@key, %{now | microsecond: {usec, 6}})

    def clear, do: :persistent_term.erase(@key)
  end

  @admin ~w(
    knowledge.area.read
    knowledge.claim.read
    networks.area.manage
    networks.member.manage
    networks.member.read
    networks.role.read
    networks.role.write
  )
  @self ~w(knowledge.area.read knowledge.claim.read networks.role.read)

  @areas [
    %{
      "id" => "comercial",
      "owner" => "role:boss",
      "policy" => %{"level" => "open", "defaultVisibility" => "internal"}
    },
    %{"id" => "nominas", "parent" => "comercial", "owner" => "role:boss"},
    %{
      "id" => "finanzas",
      "owner" => "role:boss",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "role:lawyer"}
    }
  ]

  @now ~U[2026-12-18 10:00:00Z]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    original = Application.get_env(:tejente_networks, Tejente.Networks.Networks)
    ControlledClock.set(@now)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(original, :clock, ControlledClock)
    )

    on_exit(fn ->
      ControlledClock.clear()
      Application.put_env(:tejente_networks, Tejente.Networks.Networks, original)
    end)

    network = create_network(unique("acc"), @areas)

    tokens = %{
      "admin" => member(network, "root", :person, [], @admin, true),
      "luis" => member(network, "luis", :person, [], @self),
      "pat" => member(network, "pat", :person, [], @self),
      "eva" => member(network, "eva", :person, [], @admin, false)
    }

    mcp = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, mcp: mcp, network: network, port: port, tokens: tokens}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  defp role(mcp, who, args), do: mcp.(who, "role", args)

  defp level(mcp, who, actor, area) do
    body = ok(role(mcp, who, %{"action" => "effective", "actorId" => actor, "area" => area}))
    [%{"level" => level} | _] = body["areas"]
    level
  end

  defp grant(mcp, actor, role_id, extra \\ %{}) do
    ok(
      mcp.(
        "admin",
        "role",
        Map.merge(%{"action" => "assign", "actorId" => actor, "roles" => [role_id]}, extra)
      )
    )
  end

  defp create_role(mcp, name, matrix, template) do
    args =
      %{
        "action" => "create",
        "requestId" => unique("req"),
        "name" => name,
        "matrix" => matrix
      }
      |> then(&if(template, do: Map.put(&1, "template", template), else: &1))

    ok(role(mcp, "admin", args))["id"]
  end

  test "acceptance: the eight steps of the roles work in a simulation network", %{
    mcp: mcp,
    network: network,
    tokens: tokens
  } do
    # The fixture restricts comercial to role cells: otherwise its internal audience lets every person
    # write there (ADR-065). Finanzas keeps its role:lawyer audience (invisible to everybody else).
    ok(
      role(mcp, "admin", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => "role:external-collaborator",
        "set" => [%{"area" => "comercial", "visibility" => "discoverable"}]
      })
    )

    # 1. Create an own role from a template with a matrix by area.
    auditor =
      create_role(
        mcp,
        "Auditor",
        [%{"area" => "comercial", "level" => "read"}, %{"area" => "finanzas", "level" => "read"}],
        "reader"
      )

    card = ok(role(mcp, "admin", %{"action" => "get", "id" => auditor}))
    assert %{"id" => "role:auditor", "state" => "active", "template" => "reader"} = card
    matrix = Map.new(card["matrix"], &{&1["area"], &1["level"]})
    assert %{"comercial" => "read", "nominas" => "read", "finanzas" => "read"} = matrix

    # 2. Assign it with an end date; when it expires it stops applying without any sweep.
    until = DateTime.add(@now, 30 * 86_400, :second)

    ok(
      mcp.("admin", "role", %{
        "action" => "assign",
        "actorId" => "luis",
        "roles" => [auditor],
        "until" => DateTime.to_iso8601(until),
        "reason" => "Temporary audit"
      })
    )

    assert level(mcp, "admin", "luis", "comercial") == "read"

    ControlledClock.set(DateTime.add(until, 60, :second))
    assert level(mcp, "admin", "luis", "comercial") == "none"

    # since SPRINT-032 a discoverable area is listed as a door (DS7): luis reads none and is only told
    # that `comercial` and its sub-area exist, with no counts and no content
    areas = ok(mcp.("luis", "list_areas", %{}))["areas"]
    assert Enum.map(areas, & &1["id"]) == ["comercial", "nominas"]
    assert Enum.all?(areas, &(&1["visibility"] == "discoverable"))

    # 3. An agent key with admin capabilities of a person without admin cannot do more than its person.
    editor = create_role(mcp, "Editor", [%{"area" => "comercial", "level" => "write"}], nil)
    grant(mcp, "eva", editor)

    # eva is not an admin of the network: the admin capability of her key is only a ceiling
    assert {"forbidden", _} = refused(mcp.("eva", "member", %{"action" => "settings"}))

    assert {"forbidden", _} =
             refused(
               role(mcp, "eva", %{
                 "action" => "create",
                 "requestId" => unique("req"),
                 "name" => "Other"
               })
             )

    who = ok(mcp.("eva", "whoami", %{}))
    key_id = who["id"]
    assert level(mcp, "admin", "eva", "comercial") == "write"

    # the agent key asks about itself: the key layer caps its person's write to read
    key_view =
      ok(role(mcp, "eva", %{"action" => "effective", "area" => "comercial"}))

    assert %{"subject" => %{"actorId" => ^key_id, "kind" => "key"}} = key_view

    assert [%{"level" => "read", "keyLimit" => %{"person" => "write", "ceiling" => "read"}}] =
             key_view["areas"]

    # and the same key may ask for its person, who keeps write
    person_view =
      ok(role(mcp, "eva", %{"action" => "effective", "actorId" => "eva", "area" => "comercial"}))

    assert [%{"level" => "write"}] = person_view["areas"]

    # 4. A sub-area is more restrictive than its mother and is never more open.
    ok(
      role(mcp, "admin", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => auditor,
        "set" => [
          %{"area" => "comercial", "level" => "write"},
          %{"area" => "nominas", "level" => "read"}
        ]
      })
    )

    grant(mcp, "pat", auditor)
    assert level(mcp, "admin", "pat", "comercial") == "write"
    assert level(mcp, "admin", "pat", "nominas") == "read"

    assert {"invalid_matrix", message} =
             refused(
               role(mcp, "admin", %{
                 "action" => "update",
                 "requestId" => unique("req"),
                 "id" => auditor,
                 "set" => [%{"area" => "nominas", "level" => "decide"}]
               })
             )

    assert message =~ "nominas" and message =~ "comercial" and message =~ "write"

    assert {"invalid_matrix", message} =
             refused(
               role(mcp, "admin", %{
                 "action" => "update",
                 "requestId" => unique("req"),
                 "id" => auditor,
                 "set" => [%{"area" => "nominas", "visibility" => "open"}]
               })
             )

    assert message =~ "comercial" and message =~ "discoverable"

    # 5. effective explains why someone does not see an invisible area.
    hidden =
      ok(
        role(mcp, "admin", %{
          "action" => "effective",
          "actorId" => "eva",
          "area" => "finanzas"
        })
      )

    assert [
             %{
               "level" => "none",
               "visibility" => "invisible",
               "visible" => false,
               "explanation" => explanation
             }
           ] = hidden["areas"]

    assert explanation =~ "none of their roles includes it"
    assert explanation =~ "invisible"

    refute Enum.any?(
             ok(role(mcp, "eva", %{"action" => "effective"}))["areas"],
             &(&1["area"] == "finanzas")
           )

    assert {"not_found", _} =
             refused(role(mcp, "pat", %{"action" => "effective", "actorId" => "eva"}))

    # 6. The preview of a role change shows who gains and who loses.
    preview_loss =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "update_role",
          "id" => auditor,
          "unset" => [%{"area" => "comercial"}]
        })
      )

    assert %{"actorId" => "pat", "area" => "comercial", "before" => "write", "after" => "none"} =
             Enum.find(preview_loss["losses"], &(&1["actorId"] == "pat"))

    preview_gain =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "grant_role",
          "actorId" => "luis",
          "roles" => [auditor]
        })
      )

    assert %{"actorId" => "luis", "area" => "comercial", "before" => "none", "after" => "write"} =
             Enum.find(preview_gain["gains"], &(&1["actorId"] == "luis"))

    # nothing of the previews was applied
    assert level(mcp, "admin", "pat", "comercial") == "write"
    assert level(mcp, "admin", "luis", "comercial") == "none"

    # 7. The network cannot be left without admin, nor can the only admin take it from itself.
    grant(mcp, "root", "role:admin", %{"reason" => "Board owner"})
    assert level(mcp, "admin", "root", "comercial") == "owner"

    assert {"last_admin", message} =
             refused(
               mcp.("admin", "role", %{
                 "action" => "unassign",
                 "actorId" => "root",
                 "roles" => ["role:admin"],
                 "reason" => "Stepping down"
               })
             )

    assert message =~ "yourself"

    assert {"last_admin", _} =
             refused(
               mcp.("admin", "member", %{
                 "action" => "update",
                 "actorId" => "root",
                 "admin" => false
               })
             )

    # 8. Granting admin remains in the assignment history.
    listed = ok(mcp.("admin", "member", %{"action" => "list"}))

    assert %{
             "actorId" => "root",
             "roleId" => "role:admin",
             "action" => "granted",
             "by" => "root",
             "reason" => "Board owner"
           } = Enum.find(listed["history"], &(&1["roleId"] == "role:admin"))

    admin_card = ok(role(mcp, "admin", %{"action" => "get", "id" => "role:admin"}))

    assert Enum.any?(
             admin_card["assignments"],
             &(&1["roleId"] == "role:admin" and &1["action"] == "granted" and
                 &1["reason"] == "Board owner")
           )

    # the simulation network is the one of this test, never Laura's
    assert network != "muse-ricardo"
    _ = tokens
  end
end

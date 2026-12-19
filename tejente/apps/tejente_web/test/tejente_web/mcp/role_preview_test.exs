defmodule TejenteWeb.Mcp.RolePreviewTest do
  # SPRINT-031: `role preview` and its coherence with `role effective`, over MCP on networks of simulation.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Networks.Shared.Infrastructure.Repo

  @admin ~w(
    knowledge.area.read
    knowledge.claim.read
    networks.area.manage
    networks.member.manage
    networks.member.read
    networks.role.read
    networks.role.write
  )
  @role_read ~w(networks.role.read)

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

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("prev"), @areas)

    tokens = %{
      "admin" => member(network, "root", :person, [], @admin, true),
      "luis" => member(network, "luis", :person, [], @role_read),
      "pat" => member(network, "pat", :person, [], @role_read)
    }

    mcp = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, mcp: mcp, network: network}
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

  defp restrict(mcp) do
    ok(
      role(mcp, "admin", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => "role:external-collaborator",
        "set" => [%{"area" => "comercial", "visibility" => "discoverable"}]
      })
    )
  end

  defp new_role(mcp, name, matrix) do
    ok(
      role(mcp, "admin", %{
        "action" => "create",
        "requestId" => unique("req"),
        "name" => name,
        "matrix" => matrix
      })
    )["id"]
  end

  defp grant(mcp, actor, role_id, extra \\ %{}) do
    ok(
      mcp.(
        "admin",
        "role",
        Map.merge(
          %{"action" => "assign", "actorId" => actor, "roles" => [role_id]},
          extra
        )
      )
    )
  end

  defp effective_level(mcp, actor, area) do
    body =
      ok(role(mcp, "admin", %{"action" => "effective", "actorId" => actor, "area" => area}))[
        "areas"
      ]

    [%{"level" => level}] = body
    level
  end

  defp entry(entries, actor, area) do
    Enum.find(entries, &(&1["actorId"] == actor and &1["area"] == area))
  end

  test "preview of removing a cell lists every person who loses access with before and after levels",
       %{mcp: mcp} do
    restrict(mcp)
    role_id = new_role(mcp, "Auditor", [%{"area" => "comercial", "level" => "write"}])
    grant(mcp, "luis", role_id)
    grant(mcp, "pat", role_id)

    preview =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "update_role",
          "id" => role_id,
          "unset" => [%{"area" => "comercial"}]
        })
      )

    assert preview["change"] == "update_role"
    assert preview["gains"] == []
    assert preview["locks"] == []

    for actor <- ["luis", "pat"] do
      assert %{"before" => "write", "after" => "none", "kind" => "person"} =
               entry(preview["losses"], actor, "comercial")
    end

    # it changed nothing: the cell and the access are still there
    card = ok(role(mcp, "admin", %{"action" => "get", "id" => role_id}))
    assert Enum.find(card["matrix"], &(&1["area"] == "comercial"))["level"] == "write"
    assert effective_level(mcp, "luis", "comercial") == "write"
  end

  test "preview of granting lists who gains; of revoking lists who loses", %{mcp: mcp} do
    restrict(mcp)
    role_id = new_role(mcp, "Analista", [%{"area" => "comercial", "level" => "read"}])

    preview_grant =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "grant_role",
          "actorId" => "luis",
          "roles" => [role_id]
        })
      )

    capture_gain = entry(preview_grant["gains"], "luis", "comercial")
    assert %{"before" => "none", "after" => "read"} = capture_gain
    assert preview_grant["losses"] == []
    assert preview_grant["locks"] == []

    # nothing was granted
    assert effective_level(mcp, "luis", "comercial") == "none"

    grant(mcp, "luis", role_id)

    preview_revoke =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "revoke_role",
          "actorId" => "luis",
          "roles" => [role_id]
        })
      )

    assert %{"before" => "read", "after" => "none"} =
             entry(preview_revoke["losses"], "luis", "comercial")

    assert preview_revoke["gains"] == []
    assert preview_revoke["locks"] == []
    assert effective_level(mcp, "luis", "comercial") == "read"
  end

  test "preview of removing role:admin from the only admin reports the lock and applies nothing",
       %{
         mcp: mcp
       } do
    restrict(mcp)

    # root is the only role:admin holder
    grant(mcp, "root", "role:admin", %{"reason" => "Board owner"})
    assert effective_level(mcp, "root", "comercial") == "owner"

    preview =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "revoke_role",
          "actorId" => "root",
          "roles" => ["role:admin"],
          "reason" => "Stepping down"
        })
      )

    assert [%{"code" => "last_admin", "message" => message}] = preview["locks"]
    assert message =~ "yourself" and message =~ "another"

    # what would be lost is still shown, and nothing changed
    assert %{"before" => "owner", "after" => "none"} =
             entry(preview["losses"], "root", "comercial")

    assert effective_level(mcp, "root", "comercial") == "owner"

    listed = ok(mcp.("admin", "member", %{"action" => "list"}))
    assert %{"roles" => ["role:admin"]} = Enum.find(listed["members"], &(&1["actorId"] == "root"))
  end

  test "preview of archiving reports admin_role_protected and role_in_use", %{mcp: mcp} do
    restrict(mcp)
    role_id = new_role(mcp, "Auditor", [%{"area" => "comercial", "level" => "read"}])
    grant(mcp, "luis", role_id)

    protected =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "archive_role",
          "id" => "role:admin"
        })
      )

    assert [%{"code" => "admin_role_protected"}] = protected["locks"]

    in_use =
      ok(
        role(mcp, "admin", %{"action" => "preview", "change" => "archive_role", "id" => role_id})
      )

    assert [%{"code" => "role_in_use", "message" => message}] = in_use["locks"]
    assert message =~ "luis"

    card = ok(role(mcp, "admin", %{"action" => "get", "id" => role_id}))
    assert card["state"] == "active"
  end

  test "applying a change and asking effective again matches what preview promised", %{mcp: mcp} do
    restrict(mcp)
    role_id = new_role(mcp, "Analista", [%{"area" => "comercial", "level" => "read"}])

    preview_grant =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "grant_role",
          "actorId" => "luis",
          "roles" => [role_id]
        })
      )

    grant(mcp, "luis", role_id)

    for change <- preview_grant["gains"] do
      assert effective_level(mcp, change["actorId"], change["area"]) == change["after"]
    end

    preview_set =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "update_role",
          "id" => role_id,
          "set" => [%{"area" => "comercial", "level" => "write"}]
        })
      )

    assert %{"before" => "read", "after" => "write"} =
             entry(preview_set["gains"], "luis", "comercial")

    ok(
      role(mcp, "admin", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => role_id,
        "set" => [%{"area" => "comercial", "level" => "write"}]
      })
    )

    assert effective_level(mcp, "luis", "comercial") == "write"

    preview_unset =
      ok(
        role(mcp, "admin", %{
          "action" => "preview",
          "change" => "update_role",
          "id" => role_id,
          "unset" => [%{"area" => "comercial"}]
        })
      )

    assert %{"before" => "write", "after" => "none"} =
             entry(preview_unset["losses"], "luis", "comercial")

    ok(
      role(mcp, "admin", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => role_id,
        "unset" => [%{"area" => "comercial"}]
      })
    )

    assert effective_level(mcp, "luis", "comercial") == "none"
  end

  test "neither effective nor preview changes state or emits domain events; both are audited as admin reads",
       %{mcp: mcp, network: network} do
    restrict(mcp)
    role_id = new_role(mcp, "Auditor", [%{"area" => "comercial", "level" => "write"}])
    grant(mcp, "luis", role_id)

    before = counts(network)

    previous = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous) end)

    log =
      capture_log(fn ->
        ok(role(mcp, "admin", %{"action" => "effective", "actorId" => "luis"}))

        ok(
          role(mcp, "admin", %{
            "action" => "preview",
            "change" => "update_role",
            "id" => role_id,
            "unset" => [%{"area" => "comercial"}]
          })
        )

        ok(
          role(mcp, "admin", %{
            "action" => "preview",
            "change" => "grant_role",
            "actorId" => "pat",
            "roles" => [role_id]
          })
        )

        ok(
          role(mcp, "admin", %{
            "action" => "preview",
            "change" => "revoke_role",
            "actorId" => "luis",
            "roles" => [role_id]
          })
        )

        ok(
          role(mcp, "admin", %{
            "action" => "preview",
            "change" => "archive_role",
            "id" => role_id
          })
        )
      end)

    assert counts(network) == before
    assert log =~ "MCP admin:"
    assert log =~ "action=effective result=ok"
    assert log =~ "action=preview result=ok"
  end

  test "preview is admin only and errors name the field", %{mcp: mcp} do
    assert {"forbidden", _} =
             refused(
               role(mcp, "luis", %{
                 "action" => "preview",
                 "change" => "update_role",
                 "id" => "role:reader",
                 "set" => [%{"area" => "comercial", "level" => "read"}]
               })
             )

    assert {"invalid_input", message} =
             refused(role(mcp, "admin", %{"action" => "preview", "change" => "update_role"}))

    assert message =~ "id"

    assert {"invalid_input", message} =
             refused(
               role(mcp, "admin", %{
                 "action" => "preview",
                 "change" => "grant_role",
                 "actorId" => "luis"
               })
             )

    assert message =~ "roles"

    assert {"not_found", message} =
             refused(
               role(mcp, "admin", %{
                 "action" => "preview",
                 "change" => "grant_role",
                 "actorId" => "nobody",
                 "roles" => ["role:reader"]
               })
             )

    assert message =~ "nobody"
  end

  defp counts(network) do
    for {table, column} <- [
          {"roles", "network_id"},
          {"role_area_levels", "network_id"},
          {"area_visibility", "network_id"},
          {"role_history", "network_id"},
          {"memberships", "network_id"},
          {"role_assignment_history", "network_id"},
          {"admin_log", "network_id"},
          {"domain_events", "aggregate_id"}
        ],
        into: %{} do
      %{rows: [[count]]} =
        Repo.query!("SELECT count(*)::int FROM networks.#{table} WHERE #{column} = $1", [network])

      {table, count}
    end
  end
end

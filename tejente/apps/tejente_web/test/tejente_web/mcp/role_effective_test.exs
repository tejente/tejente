defmodule TejenteWeb.Mcp.RoleEffectiveTest do
  # SPRINT-031: `role effective` through MCP on networks of simulation created by the test.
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
    },
    %{
      "id" => "legal",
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

    network = create_network(unique("eff"), @areas)

    tokens = %{
      "admin" => member(network, "root", :person, [], @admin, true),
      "luis" => member(network, "luis", :person, [], @role_read),
      "pat" => member(network, "pat", :person, [], @role_read)
    }

    mcp = fn who, name, args ->
      call(port, Map.fetch!(tokens, who), network, name, args)
    end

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

  defp create_role(mcp, name, matrix, extra \\ %{}) do
    ok(
      role(
        mcp,
        "admin",
        Map.merge(
          %{
            "action" => "create",
            "requestId" => unique("req"),
            "name" => name,
            "matrix" => matrix
          },
          extra
        )
      )
    )["id"]
  end

  test "criterion 1: invisible area is explained to the admin, never named to the member, and another member gets not_found",
       %{mcp: mcp} do
    admin_view = ok(role(mcp, "admin", %{"action" => "effective", "actorId" => "luis"}))
    hidden = Enum.find(admin_view["areas"], &(&1["area"] == "finanzas"))

    assert %{
             "level" => "none",
             "visibility" => "invisible",
             "visible" => false,
             "explanation" => explanation
           } = hidden

    assert explanation =~ "none of their roles includes it"
    assert explanation =~ "invisible"

    # the member itself sees only what it sees: the invisible area is not named
    own = ok(role(mcp, "luis", %{"action" => "effective"}))
    refute Enum.any?(own["areas"], &(&1["area"] == "finanzas"))
    assert Enum.map(own["areas"], & &1["area"]) |> Enum.sort() == ["comercial", "nominas"]
    assert own["total"] == 2

    # asking for an area the caller cannot see is the same as asking for a nonexistent one
    assert {"not_found", _} =
             refused(role(mcp, "luis", %{"action" => "effective", "area" => "finanzas"}))

    assert {"not_found", _} =
             refused(role(mcp, "luis", %{"action" => "effective", "area" => "ghost"}))

    # another non-admin asking about luis gets not_found
    assert {"not_found", message} =
             refused(role(mcp, "pat", %{"action" => "effective", "actorId" => "luis"}))

    assert message =~ "luis"

    assert {"not_found", _} =
             refused(role(mcp, "luis", %{"action" => "effective", "actorId" => "pat"}))

    # the admin may ask for any area, even one the target cannot see
    admin_area =
      ok(
        role(mcp, "admin", %{"action" => "effective", "actorId" => "luis", "area" => "finanzas"})
      )

    assert [%{"area" => "finanzas", "level" => "none"}] = admin_area["areas"]
  end

  test "criterion 2: explains role, end date, inheritance, expired roles and the API key cap", %{
    mcp: mcp,
    network: network,
    port: port
  } do
    # restrict the areas to role cells: the area configuration no longer lets every person in
    ok(
      role(mcp, "admin", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => "role:external-collaborator",
        "set" =>
          for(
            area <- ~w(comercial finanzas legal),
            do: %{"area" => area, "visibility" => "discoverable"}
          )
      })
    )

    role_id = create_role(mcp, "Consultor", [%{"area" => "comercial", "level" => "write"}])
    until = DateTime.add(@now, 90 * 86_400, :second)

    ok(
      mcp.("admin", "role", %{
        "action" => "assign",
        "actorId" => "luis",
        "roles" => [role_id],
        "until" => DateTime.to_iso8601(until),
        "reason" => "Consultancy"
      })
    )

    comercial =
      ok(
        role(mcp, "admin", %{"action" => "effective", "actorId" => "luis", "area" => "comercial"})
      )

    assert [%{"level" => "write", "visible" => true, "explanation" => text, "reasons" => reasons}] =
             comercial["areas"]

    assert text =~ "role:consultor"
    assert text =~ "Consultor"
    assert text =~ DateTime.to_iso8601(until)
    assert Enum.any?(reasons, &(&1["source"] == "cell" and &1["role"] == role_id))

    # the sub-area inherits the cell of its parent, with the same end date
    nominas =
      ok(role(mcp, "admin", %{"action" => "effective", "actorId" => "luis", "area" => "nominas"}))

    assert [%{"level" => "write", "explanation" => text, "reasons" => reasons}] =
             nominas["areas"]

    assert text =~ "inherited from comercial"
    assert text =~ DateTime.to_iso8601(until)
    assert Enum.any?(reasons, &(&1["source"] == "inherited" and &1["from"] == "comercial"))

    # an agent key with no write capability reads even when its person writes
    ok(
      role(mcp, "admin", %{
        "action" => "create",
        "requestId" => unique("req"),
        "name" => "Writer",
        "matrix" => [%{"area" => "comercial", "level" => "write"}]
      })
    )

    token = member(network, "eva", :person, ["role:writer"], @role_read)
    who = call(port, token, network, "whoami", %{}) |> ok()
    key_id = who["id"]

    key_view =
      call(port, token, network, "role", %{"action" => "effective", "actorId" => key_id})
      |> ok()

    assert %{"subject" => %{"kind" => "key"}, "key" => %{"ceiling" => "read"}} = key_view
    key_area = Enum.find(key_view["areas"], &(&1["area"] == "comercial"))

    assert %{
             "level" => "read",
             "keyLimit" => %{"person" => "write", "ceiling" => "read", "level" => "read"},
             "explanation" => text
           } = key_area

    assert text =~ "Its API key limits it to read"
    assert text =~ "role:writer"

    # its person, asked by the same key, keeps the person level
    person_view =
      call(port, token, network, "role", %{"action" => "effective", "actorId" => "eva"}) |> ok()

    assert Enum.find(person_view["areas"], &(&1["area"] == "comercial"))["level"] == "write"
    refute Map.has_key?(person_view, "key")

    # when the assignment ends it stops applying without a sweep and the explanation says so
    ControlledClock.set(DateTime.add(until, 60, :second))

    expired =
      ok(
        role(mcp, "admin", %{"action" => "effective", "actorId" => "luis", "area" => "comercial"})
      )

    assert [%{"level" => "none", "explanation" => text}] = expired["areas"]
    assert text =~ "role:consultor"
    assert text =~ "ended on"
    assert text =~ "no active role includes it"
  end

  test "effective pages areas with limit up to 100, nextCursor and total", %{mcp: mcp} do
    first = ok(role(mcp, "admin", %{"action" => "effective", "actorId" => "luis"}))

    # the network has four areas
    assert %{"total" => 4} = first

    page =
      ok(role(mcp, "admin", %{"action" => "effective", "actorId" => "luis", "limit" => 2}))

    assert %{"total" => 4, "nextCursor" => cursor} = page
    assert length(page["areas"]) == 2

    rest =
      ok(
        role(mcp, "admin", %{
          "action" => "effective",
          "actorId" => "luis",
          "limit" => 2,
          "cursor" => cursor
        })
      )

    assert %{"total" => 4, "areas" => [_, _]} = rest
    refute Map.has_key?(rest, "nextCursor")

    assert %{error?: true, body: %{"error" => %{"message" => "limit must be between 1 and 100"}}} =
             role(mcp, "admin", %{"action" => "effective", "limit" => 500})
  end

  test "an agent key cannot ask about another member", %{network: network, port: port} do
    token = member(network, "ana", :person, [], @role_read)

    assert {"not_found", _} =
             refused(
               call(port, token, network, "role", %{"action" => "effective", "actorId" => "luis"})
             )

    # but it can ask about itself
    assert %{"areas" => [_ | _]} =
             ok(call(port, token, network, "role", %{"action" => "effective"}))
  end

  test "help and hints explain effective and preview, and errors name the field", %{mcp: mcp} do
    text = ok(mcp.("admin", "help", %{"tool" => "role"})) |> JSON.encode!()
    assert text =~ "effective"
    assert text =~ "preview"
    assert text =~ "why does someone not see"
    assert text =~ "what happens if I remove"
    assert text =~ "audited as an admin read"
    assert text =~ "admin reads in the audit"

    effective =
      ok(mcp.("admin", "help", %{"tool" => "role", "action" => "effective"})) |> JSON.encode!()

    assert effective =~ "actorId"

    preview =
      ok(mcp.("admin", "help", %{"tool" => "role", "action" => "preview"})) |> JSON.encode!()

    assert preview =~ "update_role"
    assert preview =~ "gains"

    assert {"invalid_input", message} =
             refused(
               role(mcp, "admin", %{
                 "action" => "effective",
                 "subject" => "luis"
               })
             )

    assert message =~ "actorId"

    assert {"invalid_input", message} =
             refused(role(mcp, "admin", %{"action" => "preview"}))

    assert message =~ "change"
  end
end

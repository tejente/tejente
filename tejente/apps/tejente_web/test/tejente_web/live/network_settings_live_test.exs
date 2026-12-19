defmodule TejenteWeb.NetworkSettingsLiveTest do
  # NS1, NS2, NS6: «Ajustes de la red» for the network admin.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Settings.Application.GetNetworkSettings
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
      %{"id" => "legal", "owner" => "role:lawyer", "policy" => %{"level" => "reviewed"}}
    ])

    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])
    %{conn: admin_conn, luis: luis_conn, admin: Actor.user(admin.id, [])}
  end

  defp saved(admin) do
    {:ok, settings} = GetNetworkSettings.run(%{actor: admin, network: "estudio"})
    settings
  end

  test "NS6 only admins open the screen, and the account page links to it", %{
    conn: conn,
    luis: luis
  } do
    assert {:error, {:redirect, %{to: "/n/estudio"}}} = live(luis, "/n/estudio/settings/network")
    {:ok, view, _} = live(conn, "/settings?net=estudio")
    assert has_element?(view, ~s(#network-admin a[href="/n/estudio/settings/network"]))
  end

  test "NS6 it shows the name, state, counts, the fixed id and what the network has set", %{
    conn: conn
  } do
    {:ok, view, html} = live(conn, "/n/estudio/settings/network")
    assert html =~ "Ajustes de la red"
    assert has_element?(view, "#network-state", "activa")
    assert has_element?(view, "#network-members", "2")
    assert has_element?(view, "#network-areas", "2")
    assert has_element?(view, "#network-id", "estudio")
    assert has_element?(view, ~s(input[name="network[name]"][value="estudio"]))
    refute has_element?(view, ~s(input[name="network[id]"]))
    # nothing set: the selects offer "no fijado" and the actual values are the fixed ones
    assert has_element?(view, ~s(#network_escalation option[selected][value=""]), "14 días")
    assert has_element?(view, ~s(#network_warning option[selected][value=""]), "14 días")
  end

  test "NS1 the admin renames and describes the network; the id and the header follow", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _} = live(conn, "/n/estudio/settings/network")

    html =
      view
      |> form("#network-form",
        network: %{name: "Estudio de obra", description: "Lo que sabe el estudio."}
      )
      |> render_submit()

    assert html =~ "Guardado"

    assert %{name: "Estudio de obra", description: "Lo que sabe el estudio.", id: "estudio"} =
             saved(admin)

    assert has_element?(view, ~s(input[name="network[name]"][value="Estudio de obra"]))
    assert render(view) =~ "Estudio de obra"

    html = view |> form("#network-form", network: %{name: "  "}) |> render_submit()
    assert html =~ "El nombre no puede estar vacío"
    assert saved(admin).name == "Estudio de obra"
  end

  test "NS2 the defaults are saved and shown again; a value never set is not invented", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _} = live(conn, "/n/estudio/settings/network")

    view
    |> form("#network-form",
      network: %{
        name: "estudio",
        default_ttl: "P6M",
        default_level: "protected",
        escalation_deadline: "P3D",
        expiry_warning: "P30D"
      }
    )
    |> render_submit()

    assert %{
             default_ttl: "P6M",
             default_level: "protected",
             escalation_deadline: "P3D",
             expiry_warning: "P30D"
           } = saved(admin)

    assert has_element?(view, "#network_ttl option[selected][value=P6M]")
    assert has_element?(view, "#network_escalation option[selected][value=P3D]")

    view |> form("#network-form", network: %{name: "estudio", default_ttl: ""}) |> render_submit()
    assert saved(admin).default_ttl == nil
  end

  test "NS6 a suspended network opens read only", %{conn: conn} do
    Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
      actor: Actor.system(),
      id: "estudio"
    })

    {:ok, view, html} = live(conn, "/n/estudio/settings/network")
    assert html =~ "solo lectura"
    assert has_element?(view, ~s(#network-form button[type=submit][disabled]))
  end
end

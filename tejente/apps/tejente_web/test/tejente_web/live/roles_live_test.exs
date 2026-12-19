defmodule TejenteWeb.RolesLiveTest do
  # RO1-RO3, RO7, RO8: the role catalog screens for the network admin.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Roles.Application.ArchiveRole
  alias Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository, as: Roles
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
    %{conn: admin_conn, luis: luis_conn}
  end

  test "RO7 only admins reach the roles screens", %{luis: luis} do
    assert {:error, {:redirect, %{to: "/n/estudio"}}} = live(luis, "/n/estudio/admin?tab=roles")
    assert {:error, {:redirect, %{to: "/n/estudio"}}} = live(luis, "/n/estudio/roles/partner")
  end

  test "RO7 the list shows each role with what it does, and links to its page", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=roles")
    assert html =~ "Roles de la red"
    assert has_element?(view, ~s([data-role="role:partner"]), "Partner")
    assert has_element?(view, ~s([data-role="role:partner"]), "1 persona")
    assert has_element?(view, ~s([data-role="role:partner"]), "responde de 1 área")
    assert has_element?(view, ~s([data-role="role:lawyer"]), "0 personas")
    assert has_element?(view, ~s([data-role="role:lawyer"] a[href="/n/estudio/roles/lawyer"]))
  end

  test "RO1 RO7 a role is created on the same screen and its id comes from the name", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=roles")

    html =
      view
      |> form("#role-form", role: %{name: "Jefatura de obra", description: "Dirige la obra"})
      |> render_submit()

    assert html =~ "Rol creado"
    assert has_element?(view, ~s([data-role="role:jefatura-de-obra"]), "Dirige la obra")
    assert %{name: "Jefatura de obra"} = Roles.get("estudio", "role:jefatura-de-obra")

    assert view |> form("#role-form", role: %{name: "jefatura DE obra"}) |> render_submit() =~
             "Ya hay un rol con ese nombre"

    assert view |> form("#role-form", role: %{name: "¿?"}) |> render_submit() =~
             "El nombre necesita"
  end

  test "RO7 the page of a role edits it, keeps the id and says who has it", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/roles/partner")
    assert html =~ "role:partner"
    assert has_element?(view, ~s([data-holder="ana"]))
    assert has_element?(view, ~s([data-area="projects"]), "Responde")

    html =
      view
      |> form("#role-edit-form", role: %{name: "Socio", description: "Socios del estudio"})
      |> render_submit()

    assert html =~ "Guardado"
    assert %{id: "role:partner", name: "Socio"} = Roles.get("estudio", "role:partner")
    assert has_element?(view, "h1", "Socio")
  end

  test "RO7 RO8 people are added and removed; the last one leaving warns and blocks nothing", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/roles/lawyer")
    refute has_element?(view, "[data-holder]")
    # an area answers to a role nobody holds: said, not blocked
    assert has_element?(view, "#orphan-warning", "legal")

    view |> form("#holder-form", holder: %{actor: "luis"}) |> render_submit()
    assert has_element?(view, ~s([data-holder="luis"]))
    refute has_element?(view, "#orphan-warning")

    assert render(view |> element("#remove-holder-luis")) =~ "Quitar"
    html = view |> element("#remove-holder-luis") |> render_click()
    refute has_element?(view, ~s([data-holder="luis"]))
    assert has_element?(view, "#orphan-warning", "legal")
    assert html =~ "Rol retirado"
  end

  test "RO7 marking an area on the page replaces the one that answers now", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/roles/lawyer")

    view |> element("#answer-projects") |> render_click()

    assert has_element?(view, ~s([data-area="projects"]), "Responde")
    refute has_element?(view, "#answer-projects")
    assert {:ok, config} = Tejente.Networks.Networks.Application.LoadNetworkConfig.run("estudio")
    assert Enum.find(config.areas, &(&1["id"] == "projects"))["owner"] == "role:lawyer"
  end

  test "RO2 deleting asks first, is refused while the role is in use and says by whom", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/roles/partner")
    view |> element("#ask-delete") |> render_click()
    html = view |> form("#delete-form") |> render_submit()
    assert html =~ "ana"
    assert html =~ "projects"
    assert Roles.get("estudio", "role:partner")
  end

  test "RO2 an unused role is deleted and the list no longer has it", %{conn: conn} do
    :ok = McpHelpers.seed_roles("estudio", ["role:spare"])
    {:ok, view, _} = live(conn, "/n/estudio/roles/spare")
    view |> element("#ask-delete") |> render_click()
    view |> form("#delete-form") |> render_submit()
    assert_redirect(view, "/n/estudio/admin?tab=roles")
    assert Roles.get("estudio", "role:spare") == nil
  end

  test "RO1 a role that is not in the catalog is not found", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/n/estudio/admin?tab=roles"}}} =
             live(conn, "/n/estudio/roles/ghost")
  end

  test "RO7 a suspended network reads only", %{conn: conn} do
    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=roles")
    refute has_element?(view, "#role-form")
    {:ok, view, _} = live(conn, "/n/estudio/roles/partner")
    refute has_element?(view, "#role-edit-form")
    refute has_element?(view, "#ask-delete")
  end

  test "RP11 the role page shows the matrix read only, and says it is edited through MCP", %{
    conn: conn
  } do
    {:ok, view, html} = live(conn, "/n/estudio/roles/partner")

    assert html =~ "se editan por MCP"
    assert has_element?(view, ~s([data-matrix-area="projects"]), "Dueño")
    assert has_element?(view, ~s([data-matrix-area="projects"]), "Invisible")
    assert has_element?(view, ~s([data-matrix-area="projects"]), "la lee cualquier persona")
    assert has_element?(view, ~s([data-matrix-area="legal"]), "Sin acceso")
    refute has_element?(view, "#matrix form")
    refute has_element?(view, "#matrix button")
  end

  test "RP8 RP11 an archived role is readable and offers no change", %{conn: conn} do
    admin = Actor.user(McpHelpers.user_id_of("estudio", "ana"), ~w(networks.role.write))

    {:ok, _} =
      ArchiveRole.run(%{actor: admin, network: "estudio", role_id: "role:reader", reason: "no"})

    {:ok, view, _} = live(conn, "/n/estudio/roles/reader")
    assert has_element?(view, "#archived-notice")
    refute has_element?(view, "#role-edit-form")
    refute has_element?(view, "#holder-form")
    refute has_element?(view, "#ask-delete")

    {:ok, list, _} = live(conn, "/n/estudio/admin?tab=roles")
    assert has_element?(list, ~s([data-role="role:reader"]), "archivado")
  end
end

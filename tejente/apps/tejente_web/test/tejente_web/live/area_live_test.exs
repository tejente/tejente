defmodule TejenteWeb.AreaLiveTest do
  # AR2..AR7, AH5: the area editor of the admin hub (designs EditarArea, NuevaArea) and its Áreas tab.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{
        "id" => "building",
        "owner" => "role:site-manager",
        "policy" => %{"level" => "reviewed", "ttl" => "P1Y"}
      },
      %{"id" => "roofs", "parent" => "building", "owner" => "role:site-manager"},
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    McpHelpers.seed_roles("estudio", ["role:other", "role:lawyer"])
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    {plain, user} = log_in(build_conn())
    McpHelpers.add_member("estudio", user, "luis", [])
    %{conn: admin_conn, plain: plain}
  end

  defp area(id),
    do: Enum.find(EctoSettingsRepository.search("estudio").areas, &(&1["id"] == id))

  test "WB17 AH5 only admins reach the editor and see the Administrar link in their account", %{
    conn: conn,
    plain: plain
  } do
    assert {:error, {:redirect, %{to: "/n/estudio", flash: %{"error" => _}}}} =
             live(plain, "/n/estudio/admin/areas/building")

    assert {:error, {:redirect, %{to: "/n/estudio"}}} =
             live(plain, "/n/estudio/admin/areas/new")

    {:ok, view, _} = live(plain, "/settings?net=estudio")
    refute has_element?(view, "#network-admin")

    {:ok, view, _} = live(conn, "/settings?net=estudio")
    assert has_element?(view, "#network-admin", "Administrar la red")
    assert has_element?(view, ~s(#network-admin a[href="/n/estudio/admin"]))
  end

  test "AH5 the Áreas tab lists the tree with who answers and links to the editor", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=areas")
    assert html =~ "Áreas de la red"
    assert has_element?(view, ~s([data-area="roofs"]), "Responde Site manager")
    assert has_element?(view, ~s(#edit-area-roofs[href="/n/estudio/admin/areas/roofs"]))
    assert has_element?(view, ~s(#new-area[href="/n/estudio/admin/areas/new"]))
  end

  test "AR2 the editor shows the area; saving applies from now on and says so", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/admin/areas/building")
    assert html =~ "building"
    assert has_element?(view, "#edit-form")
    # the identifier is the name and it is fixed
    refute has_element?(view, ~s(#edit-form input[name="edit[id]"]))

    html =
      view
      |> form("#edit-form",
        edit: %{
          description: "Obra y estructuras.",
          owner: "role:partner",
          level: "protected",
          ttl: "P6M",
          visibility: "internal",
          forbidden: "email\nnational_id",
          delegations: "agent:prices = renew"
        }
      )
      |> render_submit()

    assert html =~ "Cambios guardados"
    assert html =~ "las fichas ya publicadas no se tocan"

    assert %{
             "owner" => "role:partner",
             "description" => "Obra y estructuras.",
             "policy" => %{
               "level" => "protected",
               "ttl" => "P6M",
               "forbiddenData" => ["email", "national_id"],
               "delegations" => [%{"to" => "agent:prices", "actions" => ["renew"]}]
             }
           } = area("building")
  end

  test "AH5 the owner and the second owner are chosen only among the catalog roles", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")

    owners = view |> element("#edit_owner") |> render()
    assert owners =~ "role:partner" and owners =~ "role:lawyer" and owners =~ "role:other"
    refute owners =~ "role:ghost"

    steward = view |> element("#edit_steward") |> render()
    assert steward =~ "Ninguno" and steward =~ "role:lawyer"

    # a role outside the catalog sent by hand is refused and nothing is saved
    html =
      render_hook(view, "update", %{
        "edit" => %{"owner" => "role:ghost", "level" => "reviewed", "version" => "0"}
      })

    assert html =~ "role:ghost no está en el catálogo de roles"
    assert area("building")["owner"] == "role:site-manager"
  end

  test "AH5 a role nobody holds is warned about but does not stop the saving", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/projects")
    refute has_element?(view, "#owner-warning")

    html =
      view
      |> form("#edit-form", edit: %{owner: "role:lawyer"})
      |> render_change()

    assert has_element?(view, "#owner-warning", "nadie")
    assert html =~ "role:lawyer"

    assert view
           |> form("#edit-form", edit: %{owner: "role:lawyer", steward: "role:other"})
           |> render_submit() =~ "Cambios guardados"

    assert has_element?(view, "#steward-warning", "nadie")
    assert %{"owner" => "role:lawyer", "steward" => "role:other"} = area("projects")
  end

  test "AH5 an area whose role nobody holds says so when it opens", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")
    assert has_element?(view, "#owner-warning", "nadie")
  end

  test "AH5 «Así queda» follows the form", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")
    assert has_element?(view, "#preview", "Lo revisa quien responde")

    view |> form("#edit-form", edit: %{level: "protected", ttl: "P2Y"}) |> render_change()
    assert has_element?(view, "#preview", "Protegida")
    assert has_element?(view, "#preview", "2 años")
  end

  test "AH5 the editor lists the sub-areas and offers to create one", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")
    assert has_element?(view, ~s(#subareas a[href="/n/estudio/admin/areas/roofs"]))
    assert has_element?(view, ~s(#new-subarea[href="/n/estudio/admin/areas/new?parent=building"]))
  end

  test "AR2 a bad policy is refused by the core's validator and nothing is saved", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")

    html =
      render_hook(view, "update", %{
        "edit" => %{
          "owner" => "role:site-manager",
          "level" => "reviewed",
          "ttl" => "next year",
          "version" => "0"
        }
      })

    assert html =~ "No se puede guardar"
    assert html =~ "ISO 8601"
  end

  test "AR2 creates a sub-area; a bad id, a repeated id and a bad owner are explained", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/new?parent=building")
    assert has_element?(view, ~s(#create_parent option[selected][value=building]))

    create = fn fields ->
      render_hook(view, "create", %{
        "create" => Map.merge(%{"parent" => "building", "level" => "reviewed"}, fields)
      })
    end

    assert create.(%{"id" => "Fachadas Ventiladas", "owner" => "role:site-manager"}) =~
             "Usa solo minúsculas"

    assert create.(%{"id" => "roofs", "owner" => "role:site-manager"}) =~ "Ya existe un área"
    assert create.(%{"id" => "facades", "owner" => "jefatura"}) =~ "debe parecerse a"
    assert create.(%{"id" => "facades", "owner" => "role:ghost"}) =~ "no está en el catálogo"

    view
    |> form("#create-form",
      create: %{id: "facades", owner: "role:site-manager", description: "Fachadas ventiladas."}
    )
    |> render_submit()

    assert_redirect(view, "/n/estudio/admin/areas/facades")
    assert %{"parent" => "building", "description" => "Fachadas ventiladas."} = area("facades")
  end

  test "AR1 the name of a new area has at most 200 characters, and the screen says so", %{
    conn: conn
  } do
    long = String.duplicate("a", 201)
    {:ok, view, html} = live(conn, "/n/estudio/admin/areas/new")

    assert has_element?(view, ~s(#create_id[maxlength="200"]))
    assert html =~ "hasta 200"

    answer =
      view
      |> form("#create-form", create: %{id: long, owner: "role:partner"})
      |> render_submit()

    assert answer =~ "El nombre admite como máximo 200 caracteres."
    refute area(long)
  end

  test "AR1 an area with a longer name from before loads and is edited", %{conn: conn} do
    long = String.duplicate("a", 201)
    settings = EctoSettingsRepository.search("estudio")
    old = %{"id" => long, "owner" => "role:partner", "policy" => %{}}
    :ok = EctoSettingsRepository.save(%{settings | areas: settings.areas ++ [old]})

    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/#{long}")

    view
    |> form("#edit-form", edit: %{description: "Old and long."})
    |> render_submit()

    assert %{"description" => "Old and long."} = area(long)
  end

  describe "network defaults" do
    alias Tejente.Networks.Settings.Application.UpdateNetworkSettings

    defp set_defaults(admin, changes),
      do:
        {:ok, _} =
          UpdateNetworkSettings.run(Map.merge(%{actor: admin, network: "estudio"}, changes))

    defp admin_actor, do: Tejente.Shared.Actor.user(McpHelpers.user_id_of("estudio", "ana"), [])

    test "NS4 without defaults the form is as it was; with them it is preloaded", %{conn: conn} do
      {:ok, view, _} = live(conn, "/n/estudio/admin/areas/new")
      assert has_element?(view, ~s(#create_level option[selected][value=reviewed]))
      assert has_element?(view, ~s(#create_ttl option[selected][value=""]))

      set_defaults(admin_actor(), %{default_level: "protected", default_ttl: "P6M"})
      {:ok, view, _} = live(conn, "/n/estudio/admin/areas/new")
      assert has_element?(view, ~s(#create_level option[selected][value=protected]))
      assert has_element?(view, ~s(#create_ttl option[selected][value=P6M]))
    end

    test "NS4 a new area takes the preloaded values; the areas that exist do not change", %{
      conn: conn
    } do
      set_defaults(admin_actor(), %{default_level: "open", default_ttl: "P2Y"})
      {:ok, view, _} = live(conn, "/n/estudio/admin/areas/new")

      view
      |> form("#create-form", create: %{id: "finance", owner: "role:partner"})
      |> render_submit()

      {:ok, config} = Tejente.Networks.Networks.Application.LoadNetworkConfig.run("estudio")
      by_id = Map.new(config.areas, &{&1["id"], &1["policy"] || %{}})
      assert %{"level" => "open", "ttl" => "P2Y"} = by_id["finance"]
      assert by_id["building"] == %{"level" => "reviewed", "ttl" => "P1Y"}
      assert by_id["projects"] == %{"level" => "open"}
      refute Map.has_key?(by_id["roofs"], "ttl")
    end

    test "NS4 the admin can still choose another value, and «nunca» writes no expiry", %{
      conn: conn
    } do
      set_defaults(admin_actor(), %{default_ttl: "never"})
      {:ok, view, _} = live(conn, "/n/estudio/admin/areas/new")
      assert has_element?(view, ~s(#create_ttl option[selected][value=""]))

      view
      |> form("#create-form",
        create: %{id: "audit", owner: "role:partner", ttl: "P6M", level: "protected"}
      )
      |> render_submit()

      {:ok, config} = Tejente.Networks.Networks.Application.LoadNetworkConfig.run("estudio")

      assert %{"ttl" => "P6M", "level" => "protected"} =
               Enum.find(config.areas, &(&1["id"] == "audit"))["policy"]
    end
  end

  test "AR7 a form read before somebody else changed the areas is refused and the page reloads",
       %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")
    McpHelpers.seed_roles("estudio", ["role:other"])

    {:ok, _} =
      Tejente.Networks.Settings.Application.UpdateArea.run(%{
        actor: admin_actor(),
        network: "estudio",
        area_id: "projects",
        changes: %{"owner" => "role:other"}
      })

    html =
      view
      |> form("#edit-form", edit: %{owner: "role:partner", level: "reviewed", ttl: "P1Y"})
      |> render_submit()

    assert html =~ "Alguien cambió las áreas"
  end

  test "AR4 retiring an empty area: typed confirmation, then the core confirms and the area disappears",
       %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/roofs")
    view |> element("#ask-retire") |> render_click()

    assert view |> form("#retire-form", retire: %{confirm: "otra"}) |> render_submit() =~
             "Escribe «roofs» para confirmar"

    html = view |> form("#retire-form", retire: %{confirm: "roofs"}) |> render_submit()
    assert html =~ "Retirando «roofs»"
    assert has_element?(view, "#retiring")

    drain_all()
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=areas")
    refute has_element?(view, ~s([data-area="roofs"]))
  end

  test "AR6 an area with content comes back with what blocked it", %{conn: conn} do
    WebHelpers.propose("estudio", "ana", "projects", "The site opens at 7:30.")
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/projects")
    view |> element("#ask-retire") |> render_click()
    view |> form("#retire-form", retire: %{confirm: "projects"}) |> render_submit()
    drain_all()

    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/projects")
    assert has_element?(view, "#blocked", "1 ficha (activa")
    assert has_element?(view, "#edit-form")
  end

  test "AR4 an area with sub-areas cannot be retired", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")
    view |> element("#ask-retire") |> render_click()

    assert view |> form("#retire-form", retire: %{confirm: "building"}) |> render_submit() =~
             "Tiene sub-áreas"
  end

  test "AH5 an area that does not exist goes back to the tab", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/n/estudio/admin?tab=areas"}}} =
             live(conn, "/n/estudio/admin/areas/ghost")
  end

  test "WB17 a suspended network cannot be edited", %{conn: conn} do
    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=areas")
    assert html =~ "suspendida"
    assert has_element?(view, "#new-area[aria-disabled=true]")

    {:ok, view, _} = live(conn, "/n/estudio/admin/areas/building")
    assert has_element?(view, ~s(#edit-form button[type=submit][disabled]))
  end
end

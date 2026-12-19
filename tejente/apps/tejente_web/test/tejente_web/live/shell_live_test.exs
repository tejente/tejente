defmodule TejenteWeb.ShellLiveTest do
  # UX1: the member menu has four sections and the network home is Decidir.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Work.Application.Create
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  setup %{conn: conn} do
    WebHelpers.network_with_members(conn, "estudio")
  end

  test "UX1 the network home is Decidir, with the four sections in order", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio")

    assert has_element?(view, "h1", "Para decidir")

    assert Regex.scan(~r/id="nav-(\w+)"/, html, capture: :all_but_first) ==
             [["connect"], ["decide"], ["activity"], ["explore"]]

    assert has_element?(view, ~s(a#nav-connect[href="/n/estudio/connect"]), "Conectar")
    assert has_element?(view, ~s(a#nav-decide[href="/n/estudio"][aria-current="page"]))
    assert has_element?(view, ~s(a#nav-activity[href="/n/estudio/activity"]), "Actividad")
    assert has_element?(view, ~s(a#nav-explore[href="/n/estudio/explore"]), "Explorar")
  end

  test "UX1 the header names the network and leads to the account", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio")

    assert has_element?(view, ~s(a#net-name[href="/networks?todas=1"]), "estudio")
    assert has_element?(view, ~s(a#account[href="/settings?net=estudio"]))
  end

  test "UX1 the menu has no entry for the screens that left it", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio")
    menu = view |> element("nav.cj-nav") |> render()

    for word <- ~w(Preguntar Aportar Mapa Documentos Trabajo Claves Costes Administrar) do
      refute menu =~ word
    end
  end

  test "UX1 Decidir carries the pending count" do
    owner = WebHelpers.owner_conn("estudio", "marta")
    WebHelpers.propose("estudio", "ana", "rules", "Meetings end on time.")

    {:ok, view, _} = live(owner, "/n/estudio")
    assert has_element?(view, "#nav-decide .cj-count", "1")
  end

  test "UX1 each section marks itself", %{conn: conn} do
    for {path, section} <- [
          {"/n/estudio/connect", "connect"},
          {"/n/estudio/activity", "activity"},
          {"/n/estudio/explore", "explore"},
          {"/n/estudio/documents", "explore"},
          {"/n/estudio/work", "explore"}
        ] do
      {:ok, view, _} = live(conn, path)
      assert has_element?(view, ~s(a#nav-#{section}[aria-current="page"])), path
    end
  end

  test "UX1 Explorar asks and leads to documents and work, with their counts", %{conn: conn} do
    {:ok, _} =
      Create.run(WebHelpers.deps("estudio"), "marta", %{
        request_id: "shell-work-1",
        area: "projects",
        title: "Probar la web"
      })

    {:ok, view, _} = live(conn, "/n/estudio/explore")

    assert has_element?(view, ~s(#also a[href="/n/estudio/documents"]), "Documentos (0)")
    assert has_element?(view, ~s(#also a[href="/n/estudio/work"]), "Trabajo (1)")
  end

  test "UX1 Actividad is a placeholder until its phase", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/activity")
    assert has_element?(view, "h1", "Actividad")
    assert has_element?(view, ".cj-empty")
  end

  test "UX1 old addresses redirect to the new ones", %{conn: conn} do
    assert conn |> get("/n/estudio/inbox") |> redirected_to() == "/n/estudio"

    assert conn |> get("/n/estudio/settings/api-keys") |> redirected_to() ==
             "/n/estudio/connect"
  end

  test "F8a the retired Mapa addresses lead to Explorar", %{conn: conn} do
    for path <- ~w(/map /map/areas/ventas /map/claims/abc /map/path?desde=a&hasta=b) do
      assert conn |> get("/n/estudio" <> path) |> redirected_to() == "/n/estudio/explore"
    end
  end

  test "UX1 the account page shows the e-mail, the networks, the keys and how to leave", %{
    conn: conn,
    user: user
  } do
    {:ok, view, html} = live(conn, "/settings?net=estudio")

    assert html =~ user.email
    assert has_element?(view, ~s(#settings a[href="/networks?todas=1"]))
    assert has_element?(view, ~s(#settings a[href="/n/estudio/connect"]))
    assert has_element?(view, ~s(#settings a[href="/log-out"]), "Salir")
    refute has_element?(view, "#network-admin")
    refute has_element?(view, "#instance-admin")
  end

  test "UX1 a network admin also reaches the administration and the costs", %{conn: _conn} do
    {conn, user} = log_in(build_conn())
    McpHelpers.add_member("estudio", user, "rosa", [], true)

    {:ok, view, _} = live(conn, "/settings?net=estudio")

    assert has_element?(view, ~s(#network-admin a[href="/n/estudio/admin"]))
    assert has_element?(view, ~s(#network-admin a[href="/n/estudio/admin?tab=costs"]))
  end

  test "UX1 an instance admin finds the instance screens", %{conn: _conn} do
    {conn, _user} = log_in(build_conn(), ["admin"])

    {:ok, view, _} = live(conn, "/settings")

    assert has_element?(view, ~s(#instance-admin a[href="/admin/networks"]))
  end

  test "UX1 the account page of a network one does not belong to offers nothing of it", %{
    conn: conn
  } do
    McpHelpers.create_network("ajena")

    {:ok, view, _} = live(conn, "/settings?net=ajena")

    refute has_element?(view, ~s(#settings a[href="/n/ajena/connect"]))
  end

  test "UX1 nobody logged in reaches the account page" do
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), "/settings")
  end
end

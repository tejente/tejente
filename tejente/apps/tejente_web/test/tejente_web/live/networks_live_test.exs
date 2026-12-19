defmodule TejenteWeb.NetworksLiveTest do
  # WB6: the picker of networks after signing in (mock-up AccesoRedes, states 3, 4 and 5).
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias TejenteWeb.Test.McpHelpers

  test "WB6 signing in lands on the picker, and a wrong password keeps the form with the error",
       %{conn: conn} do
    user = create_user()

    conn = post(conn, ~p"/log-in", %{user: %{email: user.email, password: "wrong password!!"}})
    html = html_response(conn, 401)
    assert html =~ "! Correo o contraseña no reconocidos"
    # the email stays, the password never comes back, and it does not say which of the two failed
    assert html =~ user.email
    refute html =~ "wrong password"

    conn = post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: user.password}})
    assert redirected_to(conn) == "/networks"
  end

  test "NS7 a network with a description shows it to its members; one without shows nothing", %{
    conn: conn
  } do
    a = McpHelpers.create_network("estudio")
    b = McpHelpers.create_network("obras")
    {conn, user} = log_in(conn)
    McpHelpers.add_member(a, user, "ana", [], true)
    McpHelpers.add_member(b, user, "ana-consulta", [])

    {:ok, _} =
      Tejente.Networks.Settings.Application.UpdateNetworkSettings.run(%{
        actor: Tejente.Shared.Actor.user(user.id, []),
        network: "estudio",
        description: "Lo que sabe el estudio."
      })

    {:ok, view, _} = live(conn, ~p"/networks")

    assert has_element?(
             view,
             ~s([data-network-card="estudio"] .network-description),
             "Lo que sabe el estudio."
           )

    refute has_element?(view, ~s([data-network-card="obras"] .network-description))
  end

  test "WB6 several networks: one card each with the papel, and a suspended one reads only", %{
    conn: conn
  } do
    a = McpHelpers.create_network("estudio")
    b = McpHelpers.create_network("obras")
    c = McpHelpers.create_network("coop")
    {conn, user} = log_in(conn)
    McpHelpers.add_member(a, user, "ana", ["role:site-manager"])
    McpHelpers.add_member(b, user, "ana-consulta", [])
    McpHelpers.add_member(c, user, "ana-socia", [])
    {:ok, _} = SuspendNetwork.run(%{actor: Tejente.Shared.Actor.system(), id: "coop"})

    {:ok, view, html} = live(conn, ~p"/networks")
    assert html =~ "Tus redes"
    assert has_element?(view, ~s([data-network-card="estudio"]), "ana · Site manager")
    assert has_element?(view, ~s([data-network-card="obras"]), "Miembro")
    assert has_element?(view, ~s([data-network-card="coop"]), "suspendida · solo lectura")
    assert has_element?(view, ~s([data-network-card="coop"] a), "Entrar para leer")
    assert has_element?(view, ~s([data-network-card="estudio"] a), "Entrar")

    assert has_element?(
             view,
             ~s([data-network-card="estudio"] a[href="/n/estudio/connect"]),
             "Conectar"
           )
  end

  test "WB6 a user in one network goes straight in, unless it asks for the list", %{conn: conn} do
    net = McpHelpers.create_network("estudio")
    {conn, user} = log_in(conn)
    McpHelpers.add_member(net, user, "ana", [])

    assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(conn, ~p"/networks")
    {:ok, _view, html} = live(conn, "/networks?todas=1")
    assert html =~ "Tus redes"
  end

  test "WB6 a user in no network is told how to get in", %{conn: conn} do
    McpHelpers.create_network("estudio")
    {conn, _user} = log_in(conn)

    {:ok, view, _html} = live(conn, ~p"/networks")
    assert has_element?(view, "#no-networks", "Todavía no perteneces a ninguna red")
  end

  test "WB6 a user never sees a network it does not belong to", %{conn: conn} do
    McpHelpers.create_network("secreta")
    mine = McpHelpers.create_network("estudio")
    {conn, user} = log_in(conn)
    McpHelpers.add_member(mine, user, "ana", [])
    other = McpHelpers.create_network("obras")
    McpHelpers.add_member(other, user, "ana2", [])

    {:ok, _view, html} = live(conn, ~p"/networks")
    refute html =~ "secreta"
  end

  test "WB6 the picker needs a session", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(conn, ~p"/networks")
  end
end

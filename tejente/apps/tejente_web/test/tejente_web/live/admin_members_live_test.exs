defmodule TejenteWeb.AdminMembersLiveTest do
  # AH6: the instance admin reaches the members of a network, and the reset of a password, from the
  # list of networks, without typing an address.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    {admin_conn, _admin} = log_in(conn, ["instance_admin"])
    McpHelpers.create_network("estudio", [])
    {_c, ana} = log_in(build_conn())
    McpHelpers.add_member("estudio", ana, "ana", ["role:partner"], true)
    {_c, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])
    %{conn: admin_conn, ana: ana, luis: luis}
  end

  test "AH6 from the list of networks to the members and the reset, by links", %{
    conn: conn,
    luis: luis
  } do
    {:ok, view, _} = live(conn, ~p"/admin/networks")
    assert has_element?(view, ~s(#members-estudio[href="/admin/networks/estudio/members"]))

    {:ok, view, html} =
      view |> element("#members-estudio") |> render_click() |> follow_redirect(conn)

    assert html =~ "Miembros de estudio"
    assert has_element?(view, ~s([data-member="ana"]), "Partner")
    assert has_element?(view, ~s([data-member="luis"]), luis.email)

    assert has_element?(
             view,
             ~s(#reset-luis[href="/admin/networks/estudio/members/luis/reset"])
           )

    {:ok, reset, html} = view |> element("#reset-luis") |> render_click() |> follow_redirect(conn)
    assert html =~ "Restablecer la contraseña"
    assert has_element?(reset, "#reset-form")
  end

  test "AH6 the screen has a way back to the networks and to creating accounts", %{conn: conn} do
    {:ok, view, _} = live(conn, "/admin/networks/estudio/members")
    assert has_element?(view, ~s(#back[href="/admin/networks"]))
    assert has_element?(view, ~s(#new-account[href="/admin/networks/estudio/accounts/new"]))
  end

  test "AH6 it shows neither roles' contents nor the last access, only who is in", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/admin/networks/estudio/members")
    refute html =~ "Último acceso"
  end

  test "AH6 only the instance admin gets in, and an unknown network goes back to the list", %{
    conn: conn
  } do
    {plain, _} = log_in(build_conn())

    assert {:error, {:redirect, %{to: "/", flash: %{"error" => _}}}} =
             live(plain, "/admin/networks/estudio/members")

    assert {:error, {:live_redirect, %{to: "/admin/networks"}}} =
             live(conn, "/admin/networks/ghost/members")
  end
end

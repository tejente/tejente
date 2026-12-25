defmodule TejenteWeb.InvitationPageTest do
  # IV2, IV3: the public invitation page and joining after signing in or registering.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias TejenteWeb.Test.McpHelpers

  setup do
    McpHelpers.create_network("estudio", [])
    McpHelpers.seed_roles("estudio", ["role:site-manager"])
    admin = TejenteWeb.Test.AuthHelpers.create_user()
    McpHelpers.add_member("estudio", admin, "ana", [], true)

    {:ok, %{token: token}} =
      CreateInvitation.run(%{
        actor: Tejente.Shared.Actor.user(admin.id, []),
        network: "estudio",
        email: "nuria@estudio.es",
        actor_id: "nuria",
        kind: :person,
        roles: ["role:site-manager"],
        admin: false
      })

    %{token: token}
  end

  test "IV2 a visitor sees the network, who they would be and a way to sign in or register", %{
    conn: conn,
    token: token
  } do
    html = conn |> get("/invitations/#{token}") |> html_response(200)
    assert html =~ "Te han invitado a «estudio»"
    assert html =~ "nuria"
    assert html =~ "Site manager"
    assert html =~ "Entrar y unirme"
    assert html =~ "Crear una cuenta"
    refute html =~ "accept-form"
  end

  test "IV2 unknown links look like expired ones", %{conn: conn} do
    html = conn |> get("/invitations/inv_nope_nope") |> html_response(404)
    assert html =~ "Invitación no válida"
  end

  test "IV3 signing in after opening the link comes back to it, and joining lands in the network",
       %{conn: conn, token: token} do
    user = TejenteWeb.Test.AuthHelpers.create_user()
    conn = conn |> get("/invitations/#{token}") |> recycle()
    conn = post(conn, ~p"/log-in", %{user: %{email: user.email, password: user.password}})
    assert redirected_to(conn) == "/invitations/#{token}"

    conn = conn |> recycle() |> get("/invitations/#{token}")
    assert html_response(conn, 200) =~ "Unirme a la red"
    conn = conn |> recycle() |> post("/invitations/#{token}/accept")
    assert redirected_to(conn) == "/n/estudio"
    assert {:ok, _, html} = live(recycle(conn), "/n/estudio")
    assert html =~ "nuria"
  end

  test "IV3 the registration page shows the network and role of the invitation", %{
    conn: conn,
    token: token
  } do
    conn = conn |> get("/invitations/#{token}") |> recycle()
    html = conn |> get(~p"/register") |> html_response(200)
    assert html =~ "estudio"
    assert html =~ "nuria"
    assert html =~ "Site manager"
  end

  test "IV3 registering after opening the link also comes back to it", %{conn: conn, token: token} do
    conn = conn |> get("/invitations/#{token}") |> recycle()

    conn =
      post(conn, ~p"/register", %{
        user: %{
          email: "nueva@example.com",
          password: "correct horse battery",
          password_confirmation: "correct horse battery",
          terms: "true",
          legal_shown: TejenteWeb.Test.LegalHelpers.shown()
        }
      })

    assert redirected_to(conn) == "/invitations/#{token}"
  end

  test "IV3 accepting without an account sends to sign in and keeps the link", %{
    conn: conn,
    token: token
  } do
    conn = post(conn, "/invitations/#{token}/accept")
    assert redirected_to(conn) == "/log-in"
    assert get_session(conn, "invitation_token") == token
  end

  test "IV3 a user already in the network is told so", %{conn: conn, token: token} do
    {conn, user} = log_in(conn)
    McpHelpers.add_member("estudio", user, "otro", [])
    conn = post(conn, "/invitations/#{token}/accept")
    assert redirected_to(conn) == "/n/estudio"
    assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Ya eras miembro"
  end
end

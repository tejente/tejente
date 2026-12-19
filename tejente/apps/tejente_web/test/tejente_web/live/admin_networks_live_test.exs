defmodule TejenteWeb.AdminNetworksLiveTest do
  # WB15: the instance admin manages networks (mock-up docs/design/AdminRedes.html).
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    {conn, admin} = log_in(conn, ["instance_admin"])
    McpHelpers.create_network("estudio", [])
    %{conn: conn, admin: admin}
  end

  test "WB15 lists every network with its state and members", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/networks")
    assert html =~ "Redes de la instancia"
    assert has_element?(view, ~s([data-network="estudio"]), "activa")
    assert has_element?(view, ~s([data-network="estudio"]), "0 miembros")
  end

  test "WB15 only the instance admin gets in, and it never reaches a network's claims", %{
    conn: conn,
    admin: _
  } do
    {plain, _user} = log_in(build_conn())

    assert {:error, {:redirect, %{to: "/", flash: %{"error" => _}}}} =
             live(plain, ~p"/admin/networks")

    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), ~p"/admin/networks")

    # the admin has no membership: a network's screens send it back to the picker
    McpHelpers.create_network("otra", [])
    assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, ~p"/n/otra")
  end

  test "WB15 creates a network, refuses a repeated or invalid id, and reads the areas JSON", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, ~p"/admin/networks")

    html =
      view
      |> form("#create-form", create: %{id: "Bad Id", name: "X", areas: ""})
      |> render_submit()

    assert html =~ "No se ha creado"

    html =
      view
      |> form("#create-form", create: %{id: "estudio", name: "Dup", areas: ""})
      |> render_submit()

    assert html =~ "No se ha creado"

    assert view
           |> form("#create-form", create: %{id: "nueva", name: "Nueva", areas: "{not json"})
           |> render_submit() =~
             "JSON no válido"

    areas = ~s([{"id":"projects","owner":"role:partner","policy":{"level":"open"}}])

    html =
      view
      |> form("#create-form", create: %{id: "nueva", name: "Nueva", areas: areas})
      |> render_submit()

    assert html =~ "Red creada"
    assert has_element?(view, ~s([data-network="nueva"]), "Nueva")
  end

  test "WB15 suspends and resumes", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/admin/networks")
    view |> element("#suspend-estudio") |> render_click()
    assert has_element?(view, ~s([data-network="estudio"]), "suspendida")
    view |> element("#resume-estudio") |> render_click()
    assert has_element?(view, ~s([data-network="estudio"]), "activa")
  end

  test "WB15 adds a member by user id, once", %{conn: conn} do
    other = TejenteWeb.Test.AuthHelpers.create_user()
    {:ok, view, _} = live(conn, ~p"/admin/networks")

    McpHelpers.seed_roles("estudio", ["role:partner", "role:auditor"])

    fields = %{
      network: "estudio",
      email: other.email,
      actor_id: "ana",
      kind: "person",
      roles: "role:partner, role:auditor"
    }

    assert view |> form("#member-form", member: fields) |> render_submit() =~ "Miembro añadido"
    assert has_element?(view, ~s([data-network="estudio"]), "1 miembro")
    assert view |> form("#member-form", member: fields) |> render_submit() =~ "No se ha añadido"
  end

  test "MB1 the instance admin names the first admin of a network, who then reaches its admin screens",
       %{conn: conn} do
    other = TejenteWeb.Test.AuthHelpers.create_user()
    {:ok, view, _} = live(conn, ~p"/admin/networks")

    fields = %{
      network: "estudio",
      email: other.email,
      actor_id: "ana",
      kind: "person",
      roles: "",
      admin: "true"
    }

    assert view |> form("#member-form", member: fields) |> render_submit() =~ "Miembro añadido"

    owner_conn = Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => other.token})
    assert {:ok, _, html} = live(owner_conn, "/n/estudio/admin")
    assert html =~ "Áreas de la red"
  end

  test "AUTH11 an e-mail without an account gets an invitation, and only the instance admin can look accounts up",
       %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/admin/networks")

    fields = %{
      network: "estudio",
      email: "nadie@example.com",
      actor_id: "ana",
      kind: "person",
      roles: "",
      admin: "true"
    }

    html = view |> form("#member-form", member: fields) |> render_submit()
    assert html =~ "Invitación creada"
    refute html =~ "/register"
    assert [link] = Regex.run(~r{https?://[^"<\s]+/invitations/[\w-]+}, html)

    # the link works without e-mail: whoever opens it creates the account with that address
    token = link |> String.split("/invitations/") |> List.last()

    assert {:ok, %{network: "estudio", email: "nadie@example.com", admin: true}} =
             Tejente.Networks.Memberships.Application.FindInvitation.run(token)

    plain = TejenteWeb.Test.AuthHelpers.create_user()
    admin = Tejente.Shared.Actor.user("not-admin", [])

    assert {:error, {:forbidden, "accounts.user.find"}} =
             Tejente.Accounts.Users.Application.FindUserIdByEmail.run(%{
               actor: admin,
               email: plain.email
             })
  end

  test "WB15 deleting needs the network's id typed, and leaves a tombstone", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/admin/networks")
    view |> element("#delete-estudio") |> render_click()

    assert view |> form("#delete-form", delete: %{confirm: "otra cosa"}) |> render_submit() =~
             "Escribe el identificador"

    view |> form("#delete-form", delete: %{confirm: "estudio"}) |> render_submit()
    assert has_element?(view, ~s([data-network="estudio"]), "borrada")
    refute has_element?(view, "#suspend-estudio")
  end

  test "WB15 exports the network's configuration as a download", %{conn: conn} do
    conn = get(conn, "/admin/networks/estudio/export")
    assert conn.status == 200
    assert get_resp_header(conn, "content-disposition") |> hd() =~ "estudio.json"

    assert %{"network" => %{"id" => "estudio"}, "areas" => _, "actors" => _} =
             JSON.decode!(conn.resp_body)
  end
end

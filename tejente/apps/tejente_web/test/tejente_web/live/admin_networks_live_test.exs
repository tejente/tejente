defmodule TejenteWeb.AdminNetworksLiveTest do
  # WB15: the instance admin manages networks (mock-up docs/design/AdminRedes.html).
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Memberships.Application.{AcceptInvitation, FindInvitation}
  alias TejenteWeb.Test.McpHelpers

  defmodule FailingMail do
    @behaviour TejenteWeb.Mail
    @impl true
    def deliver(_message, _config), do: {:error, :mail_failed}
  end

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

  describe "AUTH22 the first administrator" do
    setup do
      previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
          else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
      end)
    end

    defp mail(adapter),
      do:
        Application.put_env(:tejente_web, TejenteWeb.Mail,
          adapter: adapter,
          public_url: "https://tejente.example.com"
        )

    defp name_admin(view, email, name \\ "Ana Ruiz") do
      view |> element("#name-admin-estudio") |> render_click()

      view
      |> form("#name-admin-form", admin: %{name: name, email: email})
      |> render_submit()
    end

    defp token(html) do
      [link] = Regex.run(~r{https?://[^"<\s]+/invitations/[\w-]+}, html)
      link |> String.split("/invitations/") |> List.last()
    end

    test "WB15 AUTH22 a network without one offers to name it, and nothing else about people", %{
      conn: conn
    } do
      {:ok, view, _} = live(conn, ~p"/admin/networks")
      assert has_element?(view, "#admin-state-estudio", "Sin administrador")
      assert has_element?(view, "#name-admin-estudio")
      refute has_element?(view, "#withdraw-estudio")
      refute has_element?(view, "#member-form")
      refute has_element?(view, "#members-estudio")
      refute has_element?(view, "#new-account-estudio")
    end

    test "AUTH22 without mail the link is shown once, and works", %{conn: conn} do
      mail(TejenteWeb.Mail.None)
      {:ok, view, _} = live(conn, ~p"/admin/networks")
      html = name_admin(view, "nadie@example.com")

      assert {:ok, %{network: "estudio", email: "nadie@example.com", admin: true}} =
               FindInvitation.run(token(html))

      assert has_element?(view, "#admin-state-estudio", "nadie@example.com")
      {:ok, _, again} = live(conn, ~p"/admin/networks")
      refute again =~ "/invitations/"
    end

    test "AUTH22 an e-mail with an account is invited, not added", %{conn: conn} do
      mail(TejenteWeb.Mail.None)
      other = TejenteWeb.Test.AuthHelpers.create_user()
      {:ok, view, _} = live(conn, ~p"/admin/networks")
      name_admin(view, other.email)
      assert has_element?(view, ~s([data-network="estudio"]), "0 miembros")
      assert has_element?(view, "#withdraw-estudio")
    end

    for {adapter, what} <- [
          {TejenteWeb.Test.MailCapture, "sent"},
          {FailingMail, "not sent"}
        ] do
      test "AUTH22 with mail the link is in no answer, when the mail is #{what}", %{conn: conn} do
        mail(unquote(adapter))
        {:ok, view, _} = live(conn, ~p"/admin/networks")
        html = name_admin(view, "nadie@example.com")
        refute html =~ "/invitations/"
        refute render(view) =~ "inv_"
        assert has_element?(view, "#withdraw-estudio")
        if unquote(what) == "not sent", do: assert(html =~ "No se ha podido enviar")
      end
    end

    test "AUTH22 a platform account is refused with its reason", %{conn: conn} do
      platform = TejenteWeb.Test.AuthHelpers.create_user(["operator"])
      {:ok, view, _} = live(conn, ~p"/admin/networks")
      html = name_admin(view, platform.email)
      assert html =~ "permisos sobre toda la instancia"
      assert has_element?(view, "#name-admin-estudio")
    end

    test "AUTH22 a name already used in the network is said, not invited", %{conn: conn} do
      other = TejenteWeb.Test.AuthHelpers.create_user()
      McpHelpers.add_member("estudio", other, "ana-ruiz")
      {:ok, view, _} = live(conn, ~p"/admin/networks")
      assert name_admin(view, "nadie@example.com") =~ "ya se usa en esta red"
      assert has_element?(view, "#admin-state-estudio", "Sin administrador")
    end

    test "AUTH22 withdraws and invites another; the old link stops working", %{conn: conn} do
      mail(TejenteWeb.Mail.None)
      {:ok, view, _} = live(conn, ~p"/admin/networks")
      old = token(name_admin(view, "uno@example.com"))

      view |> element("#withdraw-estudio") |> render_click()
      new = token(name_admin(view, "dos@example.com"))

      assert {:error, _} = FindInvitation.run(old)
      assert {:ok, _} = FindInvitation.run(new)
    end

    test "AUTH22 MB1 once accepted, the row offers nothing about people, and they administer", %{
      conn: conn
    } do
      mail(TejenteWeb.Mail.None)
      other = TejenteWeb.Test.AuthHelpers.create_user()
      {:ok, view, _} = live(conn, ~p"/admin/networks")
      token = token(name_admin(view, other.email))
      {:ok, _} = AcceptInvitation.run(%{user_id: other.id, token: token})

      {:ok, view, _} = live(conn, ~p"/admin/networks")
      assert has_element?(view, "#admin-state-estudio", "Tiene administrador")
      refute has_element?(view, "#name-admin-estudio")
      refute has_element?(view, "#withdraw-estudio")

      owner = Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => other.token})
      assert {:ok, _, html} = live(owner, "/n/estudio/admin")
      assert html =~ "Áreas de la red"
    end

    test "AH6 AUTH22 the screens about the people of a network are gone", %{conn: conn} do
      for path <- [
            "/admin/networks/estudio/members",
            "/admin/networks/estudio/accounts/new",
            "/admin/networks/estudio/members/ana/reset"
          ] do
        assert get(conn, path).status == 404
      end
    end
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

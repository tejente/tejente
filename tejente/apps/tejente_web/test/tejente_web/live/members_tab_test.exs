defmodule TejenteWeb.MembersTabTest do
  # MB2, IV1, IV4, ML2, AH1: the Miembros tab of the admin hub: who is in, invitations and privacy. One member is
  # edited on its own page (member_live_test.exs).
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Mail
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    McpHelpers.seed_roles("estudio", ["role:site-manager"])
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])

    previous = Application.get_env(:tejente_web, Mail)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, Mail, previous),
        else: Application.delete_env(:tejente_web, Mail)
    end)

    Application.delete_env(:tejente_web, Mail)
    %{conn: admin_conn, luis: luis_conn}
  end

  defp mail_to_test(result \\ {:ok, 200, "{}"}) do
    test = self()

    Application.put_env(:tejente_web, Mail,
      adapter: Mail.Resend,
      api_key: "re_k",
      from: "Red <red@estudio.es>",
      public_url: "https://red.estudio.es",
      post: fn _url, _headers, body ->
        send(test, {:mail, JSON.decode!(body)})
        result
      end
    )
  end

  defp invite(view, fields) do
    if has_element?(view, "#show-invite"), do: view |> element("#show-invite") |> render_click()

    view
    |> form("#invite-form",
      invite:
        Map.merge(
          %{
            email: "nuria@estudio.es",
            actor_id: "nuria",
            kind: "person",
            roles: "role:site-manager",
            admin: "false"
          },
          fields
        )
    )
    |> render_submit()
  end

  test "WB17 only admins reach the members screen", %{luis: luis} do
    assert {:error, {:redirect, %{to: "/n/estudio"}}} = live(luis, "/n/estudio/admin?tab=members")
  end

  test "MB2 lists members with their roles and who administers", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=members")
    assert html =~ "Administrar no da acceso a las fichas"
    assert has_element?(view, ~s([data-member="ana"]), "administra")
    assert has_element?(view, ~s([data-member="ana"]), "Partner")
    assert has_element?(view, ~s([data-member="luis"]), "Persona")
  end

  test "IV1 inviting e-mails the link (after saving), shows it once, and the person can join with it",
       %{conn: conn} do
    mail_to_test()
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")
    html = invite(view, %{})

    assert html =~ "Hemos enviado el enlace por correo"
    assert_receive {:mail, %{"to" => ["nuria@estudio.es"], "text" => text}}
    [link] = Regex.run(~r{https://red\.estudio\.es/invitations/\S+}, text)
    assert html =~ link
    assert has_element?(view, ~s([data-invitation]), "nuria")

    # the link works for a logged-in user, once
    {joiner, _user} = log_in(build_conn())
    path = URI.parse(link).path
    html = joiner |> get(path) |> html_response(200)
    assert html =~ "Te han invitado a «estudio»"
    conn2 = joiner |> post(path <> "/accept")
    assert redirected_to(conn2) == "/n/estudio"
    assert {:ok, _, html} = live(joiner, "/n/estudio")
    assert html =~ "nuria"
    assert joiner |> get(path) |> html_response(404) =~ "Invitación no válida"
  end

  test "ML1 without mail configured, or when sending fails, the screen says so and still shows the link",
       %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")
    html = invite(view, %{})
    assert html =~ "no envía correos"
    assert html =~ "/invitations/inv_"

    mail_to_test({:ok, 500, "boom"})
    html = invite(view, %{email: "pablo@estudio.es", actor_id: "pablo"})
    assert html =~ "No se pudo enviar el correo"
    assert html =~ "/invitations/inv_"
  end

  test "IV1 a taken name and a bad e-mail are explained, and no mail goes out", %{conn: conn} do
    mail_to_test()
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")
    assert invite(view, %{actor_id: "luis"}) =~ "«luis» ya está en uso"
    assert invite(view, %{email: "nope"}) =~ "El correo no es válido"
    refute_received {:mail, _}
  end

  test "IV4 resend sends a new link and revoke closes the invitation", %{conn: conn} do
    mail_to_test()
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")
    invite(view, %{})
    assert_receive {:mail, %{"text" => first}}
    [old] = Regex.run(~r{/invitations/\S+}, first)

    id =
      view
      |> element("[data-invitation]")
      |> render()
      |> then(&Regex.run(~r/data-invitation="([^"]+)"/, &1))
      |> List.last()

    view |> element("#resend-#{id}") |> render_click()
    assert_receive {:mail, %{"text" => second}}
    refute second =~ old

    view |> element("#revoke-#{id}") |> render_click()
    assert has_element?(view, ~s([data-invitation]), "revocada")
  end

  test "WB17 a suspended network cannot invite", %{conn: conn} do
    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")

    assert has_element?(view, "#show-invite[disabled]")
  end

  test "MB7 the admin sees the e-mails and turns them on for the others", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=members")
    assert html =~ "@"

    view
    |> form("#sharing-form", sharing: %{show_member_emails: "true"})
    |> render_submit()

    {:ok, again, _html} = live(conn, "/n/estudio/admin?tab=members")
    assert has_element?(again, "#sharing-form input[name='sharing[show_member_emails]'][checked]")
  end

  test "AH3 the list links each member to its own page and keeps the password options", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")
    assert has_element?(view, ~s(#member-luis[href="/n/estudio/admin/members/luis"]))
    assert has_element?(view, ~s(#new-account[href="/n/estudio/members/new-account"]))
    assert has_element?(view, ~s(#reset-luis[href="/n/estudio/members/luis/reset"]))
    refute has_element?(view, "#reset-ana")
  end
end

defmodule TejenteWeb.PasswordResetLiveTest do
  # AUTH15 (redesign F1, mock-up RestablecerClave): an admin resets a lost password.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, FindActorByApiKey}
  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, LogIn}
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [])
    McpHelpers.create_network("globex", [])
    {boss_conn, boss} = log_in(conn)
    McpHelpers.add_member("estudio", boss, "jefa", [], true)
    {_c, ana} = log_in(build_conn())
    McpHelpers.add_member("estudio", ana, "ana", ["role:finanzas"])
    %{conn: boss_conn, boss: boss, ana: ana}
  end

  defp key_of(user) do
    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: "agente de ana",
        permissions: ["knowledge.claim.read"],
        network: "estudio",
        actor: user.actor
      })

    token
  end

  test "AUTH15 shows who is reset and what it will do, and asks nothing else", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/members/ana/reset")

    assert html =~ "Restablecer la contraseña"
    assert has_element?(view, "#person", "ana")
    assert html =~ "Su contraseña actual deja de valer"
    assert html =~ "Se cierran sus sesiones abiertas"
    assert html =~ "Sus agentes siguen conectados"
    assert has_element?(view, ~s(#reset-form input[type=checkbox][name="reset[agents]"]))
  end

  test "AUTH15 resetting gives a temporary password once and closes the sessions", %{
    conn: conn,
    ana: ana
  } do
    {:ok, view, _} = live(conn, "/n/estudio/members/ana/reset")
    view |> form("#reset-form", reset: %{agents: "false"}) |> render_submit()

    html = render(view)

    assert [pw] =
             Regex.run(~r/([a-z]+-[a-z]+-[a-z]+-[a-z]+-\d{3})/, html, capture: :all_but_first)

    assert has_element?(view, "#handover", "Contraseña temporal: " <> pw)
    assert html =~ "no se volverá a mostrar"
    assert html =~ "sesiones cerradas"
    refute html =~ "agentes desconectados"

    assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: ana.token})
    assert {:error, :invalid_credentials} = LogIn.run(%{email: ana.email, password: ana.password})
    assert {:password_change_required, _} = LogIn.run(%{email: ana.email, password: pw})

    {:ok, _fresh, fresh_html} = live(conn, "/n/estudio/members/ana/reset")
    refute fresh_html =~ pw
  end

  test "AUTH15 the agents go too only when the admin ticks it", %{conn: conn, ana: ana} do
    key = key_of(ana)

    {:ok, view, _} = live(conn, "/n/estudio/members/ana/reset")
    view |> form("#reset-form", reset: %{agents: "false"}) |> render_submit()
    assert {:ok, _} = FindActorByApiKey.run(%{token: key})

    {:ok, view, _} = live(conn, "/n/estudio/members/ana/reset")
    view |> form("#reset-form", reset: %{agents: "true"}) |> render_submit()
    assert render(view) =~ "agentes desconectados"
    assert {:error, _} = FindActorByApiKey.run(%{token: key})
  end

  test "AUTH15 a person of another network too cannot be reset by a network admin", %{
    conn: conn,
    ana: ana
  } do
    McpHelpers.add_member("globex", ana, "ana-g", [])
    {:ok, view, html} = live(conn, "/n/estudio/members/ana/reset")

    assert html =~ "Solo quien administra la instancia"
    refute has_element?(view, "#reset-form button[type=submit]")
    assert {:ok, _} = LogIn.run(%{email: ana.email, password: ana.password})
  end

  test "AUTH15 the instance admin resets that person", %{ana: ana} do
    McpHelpers.add_member("globex", ana, "ana-g", [])
    {conn, _} = log_in(build_conn(), ["instance_admin"])

    {:ok, view, _} = live(conn, "/admin/networks/estudio/members/ana/reset")
    view |> form("#reset-form", reset: %{agents: "false"}) |> render_submit()
    assert has_element?(view, "#temporary-password")
  end

  test "AUTH15 somebody who is not in the network is not found; a non-admin is sent away", %{
    conn: conn
  } do
    {:ok, _view, html} = live(conn, "/n/estudio/members/nadie/reset")
    assert html =~ "No encuentras a esa persona"

    {plain_conn, plain} = log_in(build_conn())
    McpHelpers.add_member("estudio", plain, "pedro", [])

    assert {:error, {:redirect, %{to: "/n/estudio"}}} =
             live(plain_conn, "/n/estudio/members/ana/reset")
  end
end

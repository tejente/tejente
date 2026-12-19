defmodule TejenteWeb.AccountNewLiveTest do
  # AUTH14 (redesign F1, mock-up AltaUsuario): an admin gives a person an account with a temporary password.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.{FindUserIdByEmail, LogIn}
  alias Tejente.Networks.Memberships.Application.ListMembers
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [])
    McpHelpers.seed_roles("estudio", ["role:comercial"])
    {boss_conn, boss} = log_in(conn)
    McpHelpers.add_member("estudio", boss, "jefa", [], true)
    {plain_conn, plain} = log_in(build_conn())
    McpHelpers.add_member("estudio", plain, "ana", [])
    %{conn: boss_conn, boss: boss, plain_conn: plain_conn}
  end

  defp create(view, overrides \\ %{}) do
    account =
      Map.merge(
        %{
          email: "pablo-#{System.unique_integer([:positive])}@example.com",
          actor_id: "pablo-#{System.unique_integer([:positive])}",
          roles: "role:comercial",
          admin: "false"
        },
        overrides
      )

    view |> form("#account-form", account: account) |> render_submit()
    account
  end

  defp password(view) do
    [text] =
      view
      |> element("#temporary-password")
      |> render()
      |> then(&Regex.run(~r/([a-z]+-[a-z]+-[a-z]+-[a-z]+-\d{3})/, &1, capture: :all_but_first))

    text
  end

  test "AUTH14 the form asks for what the account needs and offers no password", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/members/new-account")

    assert html =~ "Dar de alta a una persona"
    assert html =~ "Sin correo"
    assert has_element?(view, ~s(#account-form input[name="account[email]"]))
    assert has_element?(view, ~s(#account-form input[name="account[actor_id]"]))
    assert has_element?(view, ~s(#account-form input[name="account[roles]"]))
    assert has_element?(view, ~s(#account-form input[type=checkbox][name="account[admin]"]))
    refute has_element?(view, ~s(#account-form input[type=password]))
  end

  test "AUTH14 creating shows the temporary password once, with the message to hand over", %{
    conn: conn,
    boss: boss
  } do
    {:ok, view, _} = live(conn, "/n/estudio/members/new-account")
    account = create(view, %{admin: "true"})

    pw = password(view)
    assert pw =~ ~r/^([a-z]{4,7}-){4}\d{3}$/
    assert has_element?(view, "#handover", account.email)
    assert has_element?(view, "#handover", "Contraseña temporal: " <> pw)
    assert has_element?(view, "#handover", "Al entrar te pedirá elegir la tuya.")
    assert render(view) =~ "no se volverá a mostrar"

    {:ok, members} = ListMembers.run(%{actor: boss.actor, network: "estudio"})

    assert %{admin: true, roles: ["role:comercial"]} =
             Enum.find(members, &(&1.actor_id == account.actor_id))

    assert {:password_change_required, _} = LogIn.run(%{email: account.email, password: pw})
  end

  test "AUTH14 the password is not shown again: not on the same screen after another, nor on a reload",
       %{
         conn: conn
       } do
    {:ok, view, _} = live(conn, "/n/estudio/members/new-account")
    create(view)
    pw = password(view)

    view |> element("#another") |> render_click()
    refute render(view) =~ pw
    assert has_element?(view, "#account-form")

    {:ok, _fresh, html} = live(conn, "/n/estudio/members/new-account")
    refute html =~ pw
  end

  test "AUTH14 an e-mail that already has an account only joins, and no password is shown", %{
    conn: conn
  } do
    {_c, other} = log_in(build_conn())
    {:ok, view, _} = live(conn, "/n/estudio/members/new-account")
    create(view, %{email: other.email})

    refute has_element?(view, "#temporary-password")
    assert render(view) =~ "ya tenía cuenta"
    assert {:ok, _} = LogIn.run(%{email: other.email, password: other.password})
  end

  test "AUTH14 a name already taken, or a bad e-mail, is shown beside its field and creates nothing",
       %{
         conn: conn
       } do
    {:ok, view, _} = live(conn, "/n/estudio/members/new-account")

    account = create(view, %{actor_id: "ana"})
    assert has_element?(view, "#account_actor_id-error")
    refute has_element?(view, "#temporary-password")

    assert {:error, {:not_found, _, _}} =
             FindUserIdByEmail.run(%{actor: Actor.system(), email: account.email})

    create(view, %{email: "not-an-email"})
    assert has_element?(view, "#account_email-error", "no es válido")
  end

  test "AUTH14 only an admin of the network gets in", %{plain_conn: plain_conn} do
    assert {:error, {:redirect, %{to: "/n/estudio"}}} =
             live(plain_conn, "/n/estudio/members/new-account")
  end

  test "AUTH14 a suspended network takes no new people", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/members/new-account")

    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Actor.system(),
        id: "estudio"
      })

    {:ok, view2, _} = live(conn, "/n/estudio/members/new-account")
    assert render(view2) =~ "suspendida"
    assert has_element?(view2, "#account-form button[type=submit][disabled]")
    _ = view
  end

  test "AUTH14 the members page leads to it, and to the reset of each person", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")

    assert has_element?(view, ~s(#new-account[href="/n/estudio/members/new-account"]))
    assert has_element?(view, ~s(#reset-ana[href="/n/estudio/members/ana/reset"]))
    # an admin is not offered the reset of their own password
    refute has_element?(view, "#reset-jefa")
  end

  describe "the instance admin" do
    test "AUTH14 creates in any network from the instance screens" do
      {conn, _user} = log_in(build_conn(), ["instance_admin"])
      {:ok, view, html} = live(conn, "/admin/networks/estudio/accounts/new")

      assert html =~ "Dar de alta a una persona"
      create(view)
      assert has_element?(view, "#temporary-password")
    end

    test "AUTH14 anybody else is sent away", %{plain_conn: plain_conn} do
      assert {:error, {:redirect, %{to: "/"}}} =
               live(plain_conn, "/admin/networks/estudio/accounts/new")
    end
  end
end

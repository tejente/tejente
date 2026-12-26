defmodule TejenteWeb.FirstAdminTest do
  # The first instance admin from the environment: created at start, idempotent, never resets a password.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.LogIn
  alias TejenteWeb.Boot

  @email "root@example.com"
  @password "correct horse battery"

  setup do
    on_exit(fn -> Application.delete_env(:tejente_web, :instance_admin) end)
    :ok
  end

  defp configure(email \\ @email, password \\ @password),
    do:
      Application.put_env(:tejente_web, :instance_admin,
        email: email,
        password: password
      )

  defp login(conn, password) do
    post(conn, ~p"/log-in", %{user: %{email: @email, password: password}})
  end

  test "without the setting nothing happens" do
    assert :ok = Boot.ensure_instance_admin!()
    assert {:error, :invalid_credentials} = LogIn.run(%{email: @email, password: @password})
  end

  test "the account is created, can sign in and reaches the administration of networks", %{
    conn: conn
  } do
    configure()
    assert :ok = Boot.ensure_instance_admin!()

    conn = login(conn, @password)
    # no network yet: the onboarding comes first (ON3)
    assert redirected_to(conn) == "/setup"
    assert {:ok, _view, html} = live(recycle(conn), ~p"/admin/networks")
    assert html =~ "Redes de la instancia"
  end

  test "running it again changes nothing, and an existing account keeps its own password", %{
    conn: conn
  } do
    configure()
    :ok = Boot.ensure_instance_admin!()
    assert :ok = Boot.ensure_instance_admin!()

    configure(@email, "another password entirely")
    assert :ok = Boot.ensure_instance_admin!()
    assert redirected_to(login(conn, @password)) == "/setup"

    assert {:error, :invalid_credentials} =
             LogIn.run(%{email: @email, password: "another password entirely"})
  end

  test "an account that registered by itself becomes the instance admin on the next start", %{
    conn: conn
  } do
    {conn, _token} = TejenteWeb.Test.AuthHelpers.invited(conn, @email)

    post(conn, ~p"/register", %{
      user: %{
        password: @password,
        password_confirmation: @password,
        terms: "true",
        legal_shown: TejenteWeb.Test.LegalHelpers.shown()
      }
    })

    configure()
    assert :ok = Boot.ensure_instance_admin!()

    conn = login(build_conn(), @password)
    assert {:ok, _view, _html} = live(recycle(conn), ~p"/admin/networks")
  end

  test "a password the account rules refuse stops the start with a clear message" do
    configure(@email, "short")

    assert_raise RuntimeError,
                 ~r/TEJENTE_ADMIN_EMAIL \/ TEJENTE_ADMIN_PASSWORD refused/,
                 &Boot.ensure_instance_admin!/0
  end

  test "AUTH23 a password of another length says which one it needs, without showing it" do
    for password <- ["short", String.duplicate("a", 73)] do
      configure(@email, password)
      error = assert_raise RuntimeError, &Boot.ensure_instance_admin!/0
      assert error.message =~ "12 to 72 characters"
      refute error.message =~ password
    end
  end
end

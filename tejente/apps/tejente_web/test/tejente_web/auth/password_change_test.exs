defmodule TejenteWeb.PasswordChangeTest do
  # AUTH12 (redesign F1, mock-up CambioClave): a temporary password opens only the page that replaces it.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.{ChangeTemporaryPassword, CreateTemporaryUser, LogIn}
  alias Tejente.Shared.Actor

  @new "my own long passphrase"

  defp temporary_user do
    email = "temp-#{System.unique_integer([:positive])}@example.com"

    {:ok, %{temporary_password: password}} =
      CreateTemporaryUser.run(%{
        actor: Actor.user(Ecto.UUID.generate(), ["accounts.user.create_temporary"]),
        id: Ecto.UUID.generate(),
        email: email
      })

    %{email: email, password: password}
  end

  defp sign_in(user, password \\ nil) do
    post(build_conn(), ~p"/log-in", %{
      user: %{email: user.email, password: password || user.password}
    })
  end

  defp change(conn, new, repeat \\ nil) do
    post(conn, ~p"/change-password", %{
      user: %{password: new, password_confirmation: repeat || new}
    })
  end

  test "AUTH12 signing in with a temporary password leads to the change page, and to no session" do
    user = temporary_user()
    conn = sign_in(user)

    assert redirected_to(conn) == ~p"/change-password"
    refute get_session(conn, "user_token")
    assert get_session(conn, "change_token")
  end

  test "AUTH12 the page shows the e-mail and the rule, and takes nothing else" do
    user = temporary_user()
    conn = sign_in(user) |> recycle() |> get(~p"/change-password")

    html = html_response(conn, 200)
    assert html =~ "Elige tu contraseña"
    assert html =~ "Has entrado con una contraseña temporal"
    assert html =~ user.email
    assert html =~ "Entre 12 y 72 caracteres"
    assert html =~ ~s(autocomplete="new-password")
  end

  test "AUTH12 without the restricted session there is nothing to change" do
    assert build_conn() |> get(~p"/change-password") |> redirected_to() == ~p"/log-in"

    assert build_conn() |> change(@new) |> redirected_to() == ~p"/log-in"
  end

  test "AUTH12 every other page sends the person back to the change page" do
    conn = sign_in(temporary_user()) |> recycle()

    assert conn |> get(~p"/networks") |> redirected_to() == ~p"/change-password"
    assert {:error, {:redirect, %{to: "/change-password"}}} = live(conn, "/settings")
    assert {:error, {:redirect, %{to: "/change-password"}}} = live(conn, "/n/cualquiera")
  end

  test "AUTH12 choosing a new password replaces the temporary one and enters" do
    user = temporary_user()
    conn = sign_in(user) |> recycle() |> change(@new)

    assert redirected_to(conn) == ~p"/networks"
    assert get_session(conn, "user_token")
    refute get_session(conn, "change_token")

    assert sign_in(user) |> response(401)
    assert sign_in(user, @new) |> redirected_to() == ~p"/networks"
  end

  test "AUTH12 a password that does not match, is short or is the temporary one changes nothing" do
    user = temporary_user()
    conn = sign_in(user) |> recycle()

    assert change(conn, @new, "something else entirely") |> html_response(422) =~ "no coinciden"
    assert change(conn, "short") |> html_response(422) =~ "12 y 72"
    assert change(conn, user.password) |> html_response(422) =~ "la temporal"

    # still the same temporary password, still the change page
    assert sign_in(user) |> redirected_to() == ~p"/change-password"
  end

  test "AUTH12 an expired restricted session asks to sign in again" do
    user = temporary_user()
    signed = sign_in(user)
    Tejente.Accounts.Users.Application.LogOut.run(%{token: get_session(signed, "change_token")})
    conn = recycle(signed)

    conn = change(conn, @new)
    assert redirected_to(conn) == ~p"/log-in"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "volver a entrar"

    # and the person reads it on the page they are sent to
    assert conn |> recycle() |> get(~p"/log-in") |> html_response(200) =~ "volver a entrar"
    refute get_session(conn, "change_token")
  end

  test "AUTH12 leaving ends the restricted session" do
    user = temporary_user()
    signed = sign_in(user)
    token = get_session(signed, "change_token")

    conn = signed |> recycle() |> delete(~p"/log-out")
    assert redirected_to(conn) == ~p"/"

    assert {:error, :invalid_token} =
             ChangeTemporaryPassword.run(%{token: token, new_password: @new})
  end

  test "AUTH12 a normal sign-in is not asked to change anything" do
    {_conn, user} = log_in(build_conn())
    assert sign_in(user) |> redirected_to() == ~p"/networks"
    assert {:ok, _} = LogIn.run(%{email: user.email, password: user.password})
  end
end

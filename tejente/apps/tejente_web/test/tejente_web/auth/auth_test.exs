defmodule TejenteWeb.AuthTest do
  use TejenteWeb.Test.ConnCase, async: false

  describe "AUTH1/AUTH2 registration and session" do
    test "AUTH11 without an invitation there is no registration", %{conn: conn} do
      conn = get(conn, ~p"/register")
      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "invitación"

      conn =
        post(build_conn(), ~p"/register", %{
          user: %{
            email: "sin-invitacion@example.com",
            password: "correct horse battery",
            password_confirmation: "correct horse battery",
            terms: "true",
            legal_shown: TejenteWeb.Test.LegalHelpers.shown()
          }
        })

      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, "user_token")

      assert {:error, :invalid_credentials} =
               Tejente.Accounts.Users.Application.LogIn.run(%{
                 email: "sin-invitacion@example.com",
                 password: "correct horse battery"
               })
    end

    test "AUTH18 an account is created even if signing in is paused for its address, and says so",
         %{
           conn: conn
         } do
      email = "pausada-#{System.unique_integer([:positive])}@estudio.es"
      {conn, _token} = invited(conn, email)

      for _ <- 1..8,
          do:
            Tejente.Accounts.Users.Infrastructure.LoginThrottle.record_failure(
              email,
              DateTime.utc_now()
            )

      conn =
        post(conn, ~p"/register", %{
          user: %{
            email: email,
            password: "correct horse battery",
            password_confirmation: "correct horse battery",
            terms: "true",
            legal_shown: TejenteWeb.Test.LegalHelpers.shown()
          }
        })

      assert redirected_to(conn) == ~p"/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Cuenta creada"
      refute get_session(conn, "user_token")
    end

    test "AUTH11 the account takes the e-mail of the invitation, not the one posted", %{
      conn: conn
    } do
      {conn, token} = invited(conn, "nuria@estudio.es")

      html = conn |> get(~p"/register") |> html_response(200)
      assert html =~ "nuria@estudio.es"

      conn =
        post(conn, ~p"/register", %{
          user: %{
            email: "otra@example.com",
            password: "correct horse battery",
            password_confirmation: "correct horse battery",
            terms: "true",
            legal_shown: TejenteWeb.Test.LegalHelpers.shown()
          }
        })

      assert redirected_to(conn) == "/invitations/#{token}"

      assert {:ok, _} =
               Tejente.Accounts.Users.Application.LogIn.run(%{
                 email: "nuria@estudio.es",
                 password: "correct horse battery"
               })

      assert {:error, :invalid_credentials} =
               Tejente.Accounts.Users.Application.LogIn.run(%{
                 email: "otra@example.com",
                 password: "correct horse battery"
               })
    end

    test "register logs the user in; log out ends the session", %{conn: conn} do
      {conn, token} = invited(conn)

      conn =
        post(conn, ~p"/register", %{
          user: %{
            password: "correct horse battery",
            password_confirmation: "correct horse battery",
            terms: "true",
            legal_shown: TejenteWeb.Test.LegalHelpers.shown()
          }
        })

      assert redirected_to(conn) == "/invitations/#{token}"
      token = get_session(conn, "user_token")

      assert {:ok, %{kind: :user}} =
               Tejente.Accounts.Users.Application.FindActorBySessionToken.run(%{token: token})

      conn = conn |> recycle() |> delete(~p"/log-out")
      assert redirected_to(conn) == ~p"/"

      assert {:error, :invalid_token} =
               Tejente.Accounts.Users.Application.FindActorBySessionToken.run(%{token: token})
    end

    test "registration errors are shown on the form", %{conn: conn} do
      {conn, _token} = invited(conn)

      conn =
        post(conn, ~p"/register", %{
          user: %{
            password: "short",
            password_confirmation: "short",
            terms: "true",
            legal_shown: TejenteWeb.Test.LegalHelpers.shown()
          }
        })

      assert html_response(conn, 422) =~ "debe tener entre 12 y 72 caracteres"
    end

    test "registration refuses two different passwords", %{conn: conn} do
      {conn, _token} = invited(conn)

      conn =
        post(conn, ~p"/register", %{
          user: %{
            email: "ana@example.com",
            password: "correct horse battery",
            password_confirmation: "another horse battery",
            terms: "true",
            legal_shown: TejenteWeb.Test.LegalHelpers.shown()
          }
        })

      assert html_response(conn, 422) =~ "Las contraseñas no coinciden"
    end

    test "AUTH18 eight wrong passwords close the door, even for the right one, and say how long",
         %{
           conn: conn
         } do
      {_conn, user} = log_in(conn)

      for _ <- 1..8 do
        response =
          post(build_conn(), ~p"/log-in", %{
            user: %{email: user.email, password: "not the password!!"}
          })

        assert html_response(response, 401) =~ "Correo o contraseña no reconocidos"
      end

      response =
        post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: user.password}})

      assert html_response(response, 429) =~ "Demasiados intentos"
      assert html_response(response, 429) =~ ~r/Espera (\d+) minutos?/
      refute get_session(response, "user_token")
    end

    test "log in with valid and invalid credentials", %{conn: conn} do
      user = create_user()

      conn =
        post(conn, ~p"/log-in", %{
          user: %{email: user.email, password: "wrong password!!"}
        })

      assert html_response(conn, 401) =~ "Correo o contraseña no reconocidos"

      conn =
        post(build_conn(), ~p"/log-in", %{user: %{email: user.email, password: user.password}})

      assert redirected_to(conn) == ~p"/networks"
      assert get_session(conn, "user_token")
    end

    test "access and registration use the bare, centered shell", %{conn: conn} do
      {invited_conn, _token} = invited(conn)

      for {c, path} <- [{conn, ~p"/"}, {conn, ~p"/log-in"}, {invited_conn, ~p"/register"}] do
        html = c |> get(path) |> html_response(200)
        refute html =~ "cj-header"
        assert html =~ "cj-access-page"
      end
    end

    test "AUTH11 the home is the sign-in, with no way to sign up", %{conn: conn} do
      for path <- [~p"/", ~p"/log-in"] do
        html = conn |> get(path) |> html_response(200)
        assert html =~ ~s(id="login-form")
        refute html =~ "/register"
        refute html =~ "Crear una cuenta"
      end

      {conn, _user} = log_in(conn, [])
      assert conn |> get(~p"/") |> redirected_to() == ~p"/networks"
      html = conn |> get(~p"/networks") |> html_response(200)
      assert html =~ "Salir"
      assert html =~ "Mis redes"
    end
  end

  test "AUTH4 the outbox page needs ops.outbox.manage", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(conn, ~p"/outbox")

    {conn, _user} = log_in(conn, [])
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/outbox")
  end

  test "the roles config only grants declared permissions" do
    assert :ok = Tejente.Accounts.Users.Application.Roles.validate!()
  end
end

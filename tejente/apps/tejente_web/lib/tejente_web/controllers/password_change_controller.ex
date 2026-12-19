defmodule TejenteWeb.PasswordChangeController do
  @moduledoc """
  AUTH12 (mock-up `CambioClave`): the one page a temporary password opens. The browser holds only the
  restricted token (`change_token`), which no other screen, API or MCP door accepts; here the person chooses
  a password of their own and enters with a normal session. A controller, not a LiveView: only a plain
  request can write the session cookie.
  """
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.ChangeTemporaryPassword
  alias TejenteWeb.Auth

  def new(conn, _params) do
    case Auth.change_session(conn) do
      {_token, email} -> render(conn, :new, page(email, nil))
      nil -> redirect(conn, to: ~p"/log-in")
    end
  end

  def create(conn, %{"user" => %{"password" => password} = params}) do
    case Auth.change_session(conn) do
      nil -> redirect(conn, to: ~p"/log-in")
      {token, email} -> change(conn, token, email, password, params["password_confirmation"])
    end
  end

  def create(conn, _params), do: redirect(conn, to: ~p"/change-password")

  defp change(conn, _token, email, password, confirmation) when password != confirmation,
    do: refuse(conn, email, gettext("The passwords do not match."))

  defp change(conn, token, email, password, _confirmation) do
    input = %{token: token, new_password: password, user_agent: Auth.user_agent(conn)}

    case ChangeTemporaryPassword.run(input) do
      {:ok, session} ->
        conn |> put_flash(:info, gettext("Password saved.")) |> Auth.log_in(session)

      {:error, :same_password} ->
        refuse(conn, email, gettext("The new password cannot be the temporary one."))

      {:error, {:invalid, _module, _reason}} ->
        refuse(conn, email, gettext("The password must have between 12 and 72 characters."))

      {:error, :invalid_token} ->
        conn
        |> configure_session(renew: true)
        |> clear_session()
        |> put_flash(
          :error,
          gettext(
            "The password change has expired. You will have to sign in again with your temporary password."
          )
        )
        |> redirect(to: ~p"/log-in")
    end
  end

  defp refuse(conn, email, message) do
    conn |> put_status(:unprocessable_entity) |> render(:new, page(email, message))
  end

  defp page(email, error),
    do: [email: email, error: error, page_title: gettext("Choose your password")]
end

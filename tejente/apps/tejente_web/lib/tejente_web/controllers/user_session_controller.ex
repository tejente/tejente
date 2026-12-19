defmodule TejenteWeb.UserSessionController do
  @moduledoc "AUTH2: log in / log out (a controller: only plain requests can write the session cookie)."
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.LogIn
  alias TejenteWeb.Auth

  def new(conn, _params),
    do: render(conn, :new, form: form(%{}), error: nil, page_title: gettext("Sign in"))

  def create(conn, %{"user" => %{"email" => email, "password" => password} = params}) do
    case LogIn.run(%{email: email, password: password, user_agent: Auth.user_agent(conn)}) do
      {:ok, token} ->
        conn |> Auth.log_in(token)

      # AUTH12: a temporary password opens only the page that replaces it
      {:password_change_required, token} ->
        conn |> Auth.log_in_to_change(token, String.trim(email))

      {:error, :invalid_credentials} ->
        invalid(conn, params)

      # AUTH18: too many wrong passwords for this e-mail; the same answer whether it has an account or not
      {:error, {:too_many_attempts, seconds}} ->
        conn
        |> put_status(:too_many_requests)
        |> render(:new,
          form: form(Map.delete(params, "password")),
          page_title: gettext("Sign in"),
          error: Auth.wait_message(seconds)
        )
    end
  end

  defp invalid(conn, params) do
    conn
    |> put_status(:unauthorized)
    |> render(:new,
      form: form(Map.delete(params, "password")),
      page_title: gettext("Sign in"),
      error:
        gettext(
          "E-mail or password not recognized. Check that there are no spaces and try again."
        )
    )
  end

  def delete(conn, _params), do: conn |> Auth.log_out()

  defp form(params), do: Phoenix.Component.to_form(params, as: :user)
end

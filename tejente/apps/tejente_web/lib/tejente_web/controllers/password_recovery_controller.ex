defmodule TejenteWeb.PasswordRecoveryController do
  @moduledoc """
  PWR1..PWR5 (mock-up `AccesoRedes`, "Nueva contraseña"): forgot the password. The person asks for a link with
  their e-mail; the page says the same whether the e-mail has an account or not, and the web sends the mail
  only after the use case returned. The link opens a page to choose a new password; an expired, used or
  invented link is the same message. A controller, not a LiveView: only a plain request writes the cookie.

  The token travels in the query (Phoenix does not log it, `token` is also a filtered parameter) and the
  pages that carry it send no referrer and are not cached.
  """
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.{
    CheckPasswordRecovery,
    RecoverPassword,
    RequestPasswordRecovery
  }

  alias TejenteWeb.{Auth, Mail}
  alias TejenteWeb.Mail.{AccountMail, RecoveryMail}

  plug :private_page when action in [:edit, :update]

  def new(conn, _params), do: render(conn, :new, page_title: gettext("New password"))

  def create(conn, params) do
    email = get_in(params, ["user", "email"])

    {:ok, %{delivery: delivery}} =
      RequestPasswordRecovery.run(%{email: email, ip: client_ip(conn)})

    send_link(delivery)
    render(conn, :sent, page_title: gettext("New password"))
  end

  def edit(conn, params) do
    token = token(params)

    case CheckPasswordRecovery.run(%{token: token}) do
      :ok -> render(conn, :edit, page(token, nil))
      {:error, :invalid_token} -> invalid(conn)
    end
  end

  def update(conn, params) do
    token = token(params)
    user = params["user"] || %{}
    password = user["password"]

    if password == user["password_confirmation"],
      do: choose(conn, token, password),
      else: refuse(conn, token, gettext("The passwords do not match."))
  end

  defp choose(conn, token, password) do
    input = %{token: token, new_password: password, user_agent: Auth.user_agent(conn)}

    case RecoverPassword.run(input) do
      {:ok, session} ->
        conn |> put_flash(:info, gettext("Password saved.")) |> Auth.log_in(session)

      {:error, :same_password} ->
        refuse(conn, token, gettext("The new password cannot be the temporary one."))

      {:error, {:invalid, _module, _reason}} ->
        refuse(conn, token, gettext("The password must have between 12 and 72 characters."))

      {:error, :invalid_token} ->
        invalid(conn)
    end
  end

  defp refuse(conn, token, message) do
    conn |> put_status(:unprocessable_entity) |> render(:edit, page(token, message))
  end

  defp invalid(conn) do
    conn
    |> put_status(:gone)
    |> render(:invalid, page_title: gettext("Invalid link"))
  end

  defp page(token, error),
    do: [token: token, error: error, page_title: gettext("Choose your password")]

  defp token(params) do
    case params["token"] do
      token when is_binary(token) -> token
      _ -> nil
    end
  end

  # ML2, ML9: after the use case returned, never inside a transaction, and out of the request, with the choice
  # of the mail (ML8), so the time of the answer does not tell whether the account exists. Not logged.
  defp send_link(nil), do: :ok

  defp send_link(%{to: to, token: token, expires_at: expires_at}) do
    link = Mail.public_url() <> "/password/reset?token=" <> token
    locale = Gettext.get_locale(TejenteWeb.Gettext)

    AccountMail.deliver_later(fn ->
      RecoveryMail.build(%{
        to: to,
        link: link,
        expires_at: expires_at,
        locale: Mail.recipient_locale(to, locale)
      })
    end)
  end

  defp private_page(conn, _opts) do
    conn
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("cache-control", "no-store")
  end

  # Behind a proxy the first address of `x-forwarded-for` is the person's; it only feeds a rate limit.
  defp client_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> forwarded |> String.split(",") |> hd() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end
end

defmodule TejenteWeb.LoginCodeController do
  @moduledoc """
  CL1..CL7 (mock-up `Acceso`, "Con un código"): sign in with a six-digit code sent by e-mail. The person types
  their e-mail; the page says the same whether the e-mail has an account or not, and the mail goes out only
  after the use case returned and outside the request (`AccountMail.deliver_later/1`), so even the time of the answer
  tells nothing. They type the code, and it opens a normal session, or, for an account that still has a
  temporary password, the page that replaces it (AUTH12). A controller, not a LiveView: only a plain request
  writes the cookie. The pages are not cached.
  """
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.{RequestLoginCode, VerifyLoginCode}
  alias TejenteWeb.{Auth, Mail}
  alias TejenteWeb.Mail.{AccountMail, LoginCodeMail}

  plug :private_page

  def new(conn, _params), do: render(conn, :new, page_title: title())

  def create(conn, params) do
    email = params |> field("email") |> to_string() |> String.trim()

    {:ok, %{request_id: id, delivery: delivery}} =
      RequestLoginCode.run(%{email: email, ip: client_ip(conn)})

    send_code(delivery)
    render(conn, :code, page(email, id, nil, :sent))
  end

  def verify(conn, params) do
    email = params |> field("email") |> to_string() |> String.trim()
    id = text(params["request_id"])

    input = %{
      email: email,
      request_id: id,
      code: params |> field("code") |> text(),
      user_agent: Auth.user_agent(conn)
    }

    case VerifyLoginCode.run(input) do
      {:ok, token} ->
        Auth.log_in(conn, token)

      # AUTH12: a temporary password opens only the page that replaces it
      {:password_change_required, token} ->
        Auth.log_in_to_change(conn, token, email)

      {:error, :invalid_code} ->
        refuse(
          conn,
          :unauthorized,
          page(
            email,
            id,
            gettext("The code is not valid. It may have expired or been used: ask for another.")
          )
        )

      # AUTH18: the same wait as for wrong passwords, whether the e-mail has an account or not
      {:error, {:too_many_attempts, seconds}} ->
        refuse(conn, :too_many_requests, page(email, id, Auth.wait_message(seconds)))
    end
  end

  defp title, do: gettext("Sign in with a code")

  defp refuse(conn, status, assigns),
    do: conn |> put_status(status) |> render(:code, assigns)

  defp page(email, id, error, state \\ :error),
    do: [email: email, request_id: id, error: error, state: state, page_title: title()]

  defp field(params, name) do
    case params["user"] do
      %{} = user -> user[name]
      _ -> nil
    end
  end

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil

  # ML2, ML9: after the use case returned, never inside a transaction, and out of the request. Not logged.
  defp send_code(nil), do: :ok

  defp send_code(%{to: to, code: code, expires_at: expires_at}) do
    locale = Gettext.get_locale(TejenteWeb.Gettext)

    AccountMail.deliver_later(fn ->
      LoginCodeMail.build(%{
        to: to,
        code: code,
        expires_at: expires_at,
        locale: Mail.recipient_locale(to, locale)
      })
    end)
  end

  defp private_page(conn, _opts), do: put_resp_header(conn, "cache-control", "no-store")

  # Behind a proxy the first address of `x-forwarded-for` is the person's; it only feeds a rate limit.
  defp client_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> forwarded |> String.split(",") |> hd() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end
end

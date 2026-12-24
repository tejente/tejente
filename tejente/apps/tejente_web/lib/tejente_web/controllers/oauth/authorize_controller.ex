defmodule TejenteWeb.OAuth.AuthorizeController do
  @moduledoc """
  The authorization page of the OAuth door (OA2–OA4, OA6, request 12): the e-mail, the PIN and the consent.
  The state of the request travels between the three steps signed (the request) and encrypted (the grant,
  once the PIN was right); nothing is kept on the server until the code is issued. The PIN only exists in
  the mail and in the head of the person.
  """
  use TejenteWeb, :controller

  alias Boruta.Oauth.ResourceOwner
  alias Tejente.Accounts.OAuth.{RecordConnection, RequestPin, VerifyPin}
  alias TejenteWeb.Endpoint
  alias TejenteWeb.Mail
  alias TejenteWeb.Mail.{AccountMail, PinMail}
  alias TejenteWeb.OAuth.{AuthorizationRequest, Callbacks, Pages, Pilot, Scopes}

  @request_salt "oauth-authorize-request"
  @grant_salt "oauth-authorize-grant"
  @request_age 900
  @grant_age 600
  # Step 0: the agent sends the person here.
  def show(conn, params) do
    case AuthorizationRequest.validate(params) do
      {:ok, req} ->
        email_page(conn, req)

      {:page, message} ->
        page(conn, 400, Pages.error(message))

      {:redirect, uri, error, description, state} ->
        redirect(conn,
          external:
            Callbacks.add_query(uri, error: error, error_description: description, state: state)
        )
    end
  end

  # ML10: the mail of the network of the request, its own while it is active or the one of the instance
  defp email_page(conn, req) do
    if AccountMail.network_has_mail?(req.network) do
      page(conn, 200, Pages.email(req, sign(req), csrf()))
    else
      page(
        conn,
        503,
        Pages.error(
          gettext("This instance cannot send e-mails, so it cannot connect agents by PIN.")
        )
      )
    end
  end

  # Step 1: the e-mail. The next page is the same whether or not a PIN was sent.
  def email(conn, %{"req" => signed, "email" => email}) do
    case verify(signed) do
      {:ok, req} -> request_pin(conn, req, signed, email)
      :error -> page(conn, 400, Pages.error(expired()))
    end
  end

  defp request_pin(conn, req, signed, email) do
    request = %{
      email: email,
      network: req.network,
      client_name: req.client_name,
      scopes: req.scopes,
      ip: client_ip(conn)
    }

    case RequestPin.run(request) do
      {:ok, %{request_id: id, delivery: delivery}} ->
        send_pin(delivery)
        page(conn, 200, Pages.pin(req, signed, id, csrf()))

      {:error, _invalid} ->
        page(conn, 200, Pages.email(req, signed, csrf(), gettext("Type a valid e-mail.")))
    end
  end

  # Step 2: the PIN. Every failure says the same.
  def pin(conn, %{"req" => signed, "request_id" => id, "pin" => pin}) do
    case verify(signed) do
      {:ok, req} -> check_pin(conn, req, signed, id, pin)
      :error -> page(conn, 400, Pages.error(expired()))
    end
  end

  defp check_pin(conn, req, signed, id, pin) do
    case VerifyPin.run(%{request_id: id, pin: pin}) do
      {:ok, %{network: network} = person} when network == req.network ->
        grant =
          Phoenix.Token.encrypt(
            Endpoint,
            @grant_salt,
            Map.merge(req, Map.take(person, [:user_id, :email]))
          )

        page(conn, 200, Pages.consent(Map.put(req, :email, person.email), grant, csrf()))

      _ ->
        error =
          gettext(
            "The PIN is not correct or has expired. You can ask for it again by starting over."
          )

        page(conn, 200, Pages.pin(req, signed, id, csrf(), error))
    end
  end

  # Step 3: the person decides, ticking what they allow.
  def consent(conn, %{"grant" => grant, "decision" => decision} = params) do
    case Phoenix.Token.decrypt(Endpoint, @grant_salt, grant, max_age: @grant_age) do
      {:ok, grant} -> decide(conn, grant, decision, List.wrap(params["scopes"]))
      {:error, _} -> page(conn, 400, Pages.error(expired()))
    end
  end

  defp decide(conn, grant, "approve", ticked) do
    granted = Enum.filter(grant.scopes, &(&1 in ticked))

    if granted == [] do
      denied(conn, grant)
    else
      authorize(conn, grant, granted)
    end
  end

  defp decide(conn, grant, _decision, _ticked), do: denied(conn, grant)

  defp denied(conn, grant) do
    redirect(conn,
      external:
        Callbacks.add_query(grant.redirect_uri,
          error: "access_denied",
          error_description: "The person did not allow the connection",
          state: grant.state
        )
    )
  end

  defp authorize(conn, grant, granted) do
    net = Pilot.net_scope(grant.network)
    Scopes.ensure!(granted ++ [net])

    {:ok, _} =
      RecordConnection.run(%{
        user_id: grant.user_id,
        network: grant.network,
        client_id: grant.client_id,
        client_name: grant.client_name,
        scopes: granted
      })

    query = %{
      "client_id" => grant.client_id,
      "response_type" => "code",
      "redirect_uri" => grant.redirect_uri,
      "code_challenge" => grant.code_challenge,
      "code_challenge_method" => "S256",
      "scope" => Enum.join(granted ++ [net], " "),
      "state" => grant.state
    }

    query = Map.reject(query, fn {_k, v} -> is_nil(v) end)
    owner = %ResourceOwner{sub: grant.user_id, username: grant.email}
    Boruta.Oauth.authorize(%{conn | query_params: query, params: query}, owner, Callbacks)
  end

  # The mail goes out after the PIN exists, never inside a transaction and out of the request (ML9).
  # Nothing of it is logged.
  defp send_pin(nil), do: :ok

  defp send_pin(delivery) do
    locale = Gettext.get_locale(TejenteWeb.Gettext)

    AccountMail.deliver_later(fn ->
      PinMail.build(Map.put(delivery, :locale, Mail.recipient_locale(delivery.to, locale)))
    end)
  end

  defp expired,
    do: gettext("The request has expired. Go back to the agent's application and start again.")

  defp sign(req), do: Phoenix.Token.sign(Endpoint, @request_salt, req)

  defp verify(signed) do
    case Phoenix.Token.verify(Endpoint, @request_salt, signed, max_age: @request_age) do
      {:ok, req} -> {:ok, req}
      {:error, _} -> :error
    end
  end

  defp csrf, do: Plug.CSRFProtection.get_csrf_token()

  # Behind a proxy the first address of `x-forwarded-for` is the person's; it only feeds a rate limit.
  defp client_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> forwarded |> String.split(",") |> hd() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp page(conn, status, body) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("x-frame-options", "DENY")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_content_type("text/html")
    |> send_resp(status, body)
  end
end

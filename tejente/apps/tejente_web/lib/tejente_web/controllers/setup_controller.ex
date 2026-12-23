defmodule TejenteWeb.SetupController do
  @moduledoc """
  ON15–ON18, ON37: what step 3 of the onboarding sends. A plain request (CSRF protected): only a request can sign
  the new account in, and the page of an invitation is its answer, so a link is never kept in a cookie or an
  address. Permission and state are asked on every call.
  """
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.{LogIn, LogOut}
  alias TejenteWeb.{Auth, ClientIp, Hidden, Locale, Mail, Setup}
  alias TejenteWeb.Setup.Administrator

  # the page of the code to come back to after changing the language: never the code nor the password
  @code_page "setup_code_page"

  plug :require_authenticated
  plug :require_instance

  def create(conn, %{"who" => who, "admin" => params})
      when who in ["me", "other"] and is_map(params) do
    case Setup.state(conn.assigns.current_actor) do
      {:needs_admin, network} -> name(conn, who, network, params)
      :no_network -> redirect(conn, to: ~p"/setup")
      :done -> over(conn)
    end
  end

  def create(conn, _params), do: redirect(conn, to: ~p"/setup")

  @doc "ON37: sends the code to the e-mail of \"Me\". Without mail there is none to send."
  def code(conn, %{"admin" => %{"email" => _} = params}) do
    case {Setup.state(conn.assigns.current_actor), Mail.enabled?()} do
      {{:needs_admin, network}, true} -> send_code(conn, network, params)
      {:done, _} -> over(conn)
      _ -> redirect(conn, to: ~p"/setup")
    end
  end

  def code(conn, _params), do: redirect(conn, to: ~p"/setup")

  @doc "ON37, ON1: the page of the code again, where the language selector of that page returns to."
  def resume(conn, _params) do
    page = get_session(conn, @code_page)

    case {Setup.state(conn.assigns.current_actor), Mail.enabled?(), page} do
      {{:needs_admin, _}, true, %{"email" => email, "request_id" => id, "sent" => sent}} ->
        confirm(conn, email, id, sent: sent)

      _ ->
        redirect(conn, to: ~p"/setup")
    end
  end

  defp send_code(conn, network, params) do
    case Administrator.send_code(conn.assigns.current_actor, params["email"], ClientIp.of(conn)) do
      {:ok, sent} ->
        confirm(conn, sent.email, sent.request_id, sent: sent.sent)

      # the code already sent still works: stay on its page
      {:error, :too_many_requests} ->
        conn = put_status(conn, :too_many_requests)

        notice =
          gettext(
            "Too many codes have been asked for this e-mail or from this address. Wait an hour."
          )

        case text(params["request_id"]) do
          "" ->
            form(conn, "me", network, params, %{email: notice}, nil)

          request_id ->
            confirm(conn, text(params["email"]), request_id,
              sent: sent?(params),
              notice: notice
            )
        end

      {:error, errors} ->
        conn
        |> put_status(:unprocessable_entity)
        |> form("me", network, params, errors, nil)
    end
  end

  # what the page said of its own code; it only words the page
  defp sent?(params), do: params["sent"] != "false"

  defp confirm(conn, address, request_id, assigns) do
    page = %{
      "email" => address,
      "request_id" => request_id,
      "sent" => Keyword.get(assigns, :sent, true)
    }

    conn
    |> put_session(@code_page, page)
    |> put_resp_header("cache-control", "no-store")
    |> render(
      :confirm,
      Keyword.merge(
        [
          address: address,
          request_id: request_id,
          sent: true,
          values: %{},
          errors: %{},
          notice: nil,
          email: Setup.email(conn.assigns.current_actor),
          page_title: gettext("Confirm your e-mail")
        ],
        assigns
      )
    )
  end

  defp name(conn, "me", network, params) do
    case Administrator.create_own(conn.assigns.current_actor, network, params) do
      {:ok, account} -> enter(conn, network, account)
      {:error, error} -> refused(conn, "me", network, params, error)
    end
  end

  defp name(conn, "other", network, params) do
    case Administrator.invite(conn.assigns.current_actor, network, params) do
      {:ok, sent} ->
        conn
        # the link it may show is shown once
        |> put_resp_header("cache-control", "no-store")
        |> render(:invited,
          network: network,
          # a crash report must not print the link
          sent: %{sent | link: sent.link && Hidden.new(sent.link)},
          name: String.trim(params["name"]),
          email: Setup.email(conn.assigns.current_actor),
          page_title: gettext("Installation finished")
        )

      {:error, error} ->
        refused(conn, "other", network, params, error)
    end
  end

  # the instance session ends on the server, and the browser becomes the new account
  defp enter(conn, network, account) do
    instance = get_session(conn, "user_token")
    input = Map.put(account, :user_agent, Auth.user_agent(conn))
    result = LogIn.run(input)
    LogOut.run(%{token: instance})

    case result do
      {:ok, token} ->
        conn
        |> delete_session(@code_page)
        |> delete_session("invitation_token")
        |> Locale.carry()
        |> put_flash(:info, gettext("Account created."))
        |> Auth.log_in(token, to: ~p"/n/#{network.id}")

      # the account exists, but signing in is paused for this address (AUTH18)
      {:error, {:too_many_attempts, _seconds}} ->
        conn
        |> Locale.renew_session()
        |> put_flash(
          :info,
          gettext(
            "Account created. Wait a few minutes and sign in with your e-mail and password."
          )
        )
        |> redirect(to: ~p"/log-in")
    end
  end

  defp refused(conn, _who, _network, _params, :not_needed), do: over(conn)

  defp refused(conn, who, network, params, error) do
    {errors, notice} =
      case error do
        {:account_left, email} -> {%{}, account_left(email)}
        errors -> {errors, nil}
      end

    conn = put_status(conn, :unprocessable_entity)

    cond do
      who != "me" or not Mail.enabled?() ->
        form(conn, who, network, params, errors, notice)

      # ON37: a refused value of the page of the code goes back to it, with the request it had
      notice == nil and code_page?(params, errors) ->
        confirm(conn, text(params["email"]), text(params["request_id"]),
          sent: sent?(params),
          values: typed(params),
          errors: errors
        )

      # a request that skipped the code
      Map.has_key?(errors, :code) ->
        unsent = gettext("Send a code to your e-mail first.")
        form(conn, who, network, params, errors, unsent)

      true ->
        form(conn, who, network, params, errors, notice)
    end
  end

  defp code_page?(params, errors),
    do: text(params["request_id"]) != "" and not Map.has_key?(errors, :email)

  defp form(conn, who, network, params, errors, notice) do
    render(conn, :administrator,
      network: network,
      who: who,
      values: typed(params),
      errors: errors,
      notice: notice,
      confirm_email: Mail.enabled?(),
      email: Setup.email(conn.assigns.current_actor),
      page_title: gettext("Name its administrator")
    )
  end

  # only text goes back to the form, whatever was sent, and never the password or the code
  defp typed(params),
    do: params |> Map.take(["name", "email"]) |> Map.filter(fn {_, v} -> is_binary(v) end)

  defp text(value) when is_binary(value), do: String.trim(value)
  defp text(_value), do: ""

  defp account_left(email),
    do:
      gettext(
        "The account %{email} was created, but it could not join the network. Choose “Someone else” and invite that address: then sign in with the password you chose.",
        email: email
      )

  defp over(conn) do
    conn
    |> put_flash(:info, gettext("The network already has an administrator or an invitation."))
    |> redirect(to: ~p"/admin/networks")
  end

  defp require_authenticated(conn, _opts), do: Auth.require_authenticated(conn, [])

  defp require_instance(conn, _opts) do
    if Setup.may_create?(conn.assigns.current_actor) do
      conn
    else
      conn
      |> put_flash(:error, gettext("You are not allowed to access this page."))
      |> redirect(to: ~p"/")
      |> halt()
    end
  end
end

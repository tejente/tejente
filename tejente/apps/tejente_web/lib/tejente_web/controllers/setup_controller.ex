defmodule TejenteWeb.SetupController do
  @moduledoc """
  ON15–ON18: what step 3 of the onboarding sends. A plain request (CSRF protected): only a request can sign
  the new account in, and the page of an invitation is its answer, so a link is never kept in a cookie or an
  address. Permission and state are asked on every call.
  """
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.{LogIn, LogOut}
  alias TejenteWeb.{Auth, Hidden, Locale, Setup}
  alias TejenteWeb.Setup.Administrator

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

    conn
    |> put_status(:unprocessable_entity)
    |> render(:administrator,
      network: network,
      who: who,
      # only text goes back to the form, whatever was sent
      values: params |> Map.take(["name", "email"]) |> Map.filter(fn {_, v} -> is_binary(v) end),
      errors: errors,
      notice: notice,
      email: Setup.email(conn.assigns.current_actor),
      page_title: gettext("Name its administrator")
    )
  end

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

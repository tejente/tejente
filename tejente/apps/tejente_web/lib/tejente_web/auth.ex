defmodule TejenteWeb.Auth do
  @moduledoc """
  Authentication at the edge. The browser session holds a session token; every
  request/mount turns it into a `Tejente.Shared.Actor` (anonymous if missing or invalid)
  through Accounts, and controllers/LiveViews pass that actor to the use cases.
  `networks` and `accounts` authorize inside their use cases; `knowledge` screens
  check the `knowledge.*` capability at `TejenteWeb.Net` (ADR-034).
  """
  use TejenteWeb, :verified_routes
  use Gettext, backend: TejenteWeb.Gettext

  import Plug.Conn
  import Phoenix.Controller

  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, LogOut}
  alias Tejente.Shared.{Actor, Authorization}
  alias TejenteWeb.{Locale, LocalPath, Setup}

  @session_key "user_token"
  @change_key "change_token"
  @return_key "return_to"
  # the session is a cookie of 4 kB: a longer address would overflow it
  @return_limit 500

  # ------------------------------------------------------------------ plugs
  @doc "Plug: assigns `:current_actor` from the session."
  def fetch_current_actor(conn, _opts),
    do: assign(conn, :current_actor, actor_for(get_session(conn, @session_key)))

  @doc """
  Plug (FM31, NX16): keeps the address of the forms or the export of a network that somebody signed out
  asked for, so that
  `log_in/3` comes back to it.
  """
  def keep_return(%{method: "GET", path_info: ["n", _, "forms" | _]} = conn, _opts),
    do: keep(conn)

  # NX16: the link to the export of a demo that ends, followed signed out
  def keep_return(%{method: "GET", path_info: ["n", _, "settings", "export"]} = conn, _opts),
    do: keep(conn)

  def keep_return(conn, _opts), do: conn

  defp keep(conn) do
    cond do
      conn.assigns.current_actor.kind != :anonymous -> conn
      byte_size(conn.request_path) > @return_limit -> delete_session(conn, @return_key)
      true -> put_session(conn, @return_key, conn.request_path)
    end
  end

  @doc """
  Plug: only logged-in users (redirects to the log-in page). Somebody who holds only the restricted session
  of a temporary password is sent to the page that replaces it (AUTH12).
  """
  def require_authenticated(conn, _opts) do
    cond do
      conn.assigns.current_actor.kind == :user ->
        conn

      get_session(conn, @change_key) ->
        conn |> redirect(to: ~p"/change-password") |> halt()

      true ->
        conn
        |> put_flash(:error, "You must log in to access this page.")
        |> redirect(to: ~p"/log-in")
        |> halt()
    end
  end

  @doc "AUTH18: what a person who typed too many wrong passwords or codes is told, with the wait."
  def wait_message(seconds) do
    minutes = div(seconds + 59, 60)

    ngettext(
      "Too many attempts. Wait %{count} minute and try again.",
      "Too many attempts. Wait %{count} minutes and try again.",
      minutes
    )
  end

  @doc "What the browser said about itself, for the sessions list (AUTH16)."
  def user_agent(conn) do
    case get_req_header(conn, "user-agent") do
      [agent | _] -> agent
      [] -> nil
    end
  end

  @doc """
  Starts a fresh session that holds only the restricted token of a temporary password (AUTH12): it opens
  the page that replaces it and nothing else.
  """
  def log_in_to_change(conn, token, email) do
    back = get_session(conn, @return_key)

    conn
    |> Locale.renew_session()
    |> then(&if back, do: put_session(&1, @return_key, back), else: &1)
    |> put_session(@change_key, token)
    |> put_session("change_email", email)
    |> redirect(to: ~p"/change-password")
  end

  @doc "The restricted token and e-mail of a temporary password, if this browser holds them."
  def change_session(conn) do
    case {get_session(conn, @change_key), get_session(conn, "change_email")} do
      {token, email} when is_binary(token) -> {token, email}
      _ -> nil
    end
  end

  @doc """
  Starts a fresh session (prevents fixation) holding `token`. A language chosen as a visitor is saved in the
  account (ON2). `to:` replaces the landing of the account, and `keep:` is a map of what else the new session
  holds.
  """
  def log_in(conn, token, opts \\ []) do
    actor = actor_for(token)
    # an invitation link opened before signing in: come back to it after
    invitation = get_session(conn, "invitation_token")

    to =
      if invitation,
        do: "/invitations/" <> invitation,
        else: opts[:to] || come_back(conn) || Setup.landing(actor)

    conn
    |> Locale.save_choice(actor)
    |> Locale.renew_session()
    |> put_session(@session_key, token)
    |> then(
      &Enum.reduce(opts[:keep] || %{}, &1, fn {key, value}, conn ->
        put_session(conn, key, value)
      end)
    )
    |> redirect(to: to)
  end

  defp come_back(conn),
    do: LocalPath.or_default(get_session(conn, @return_key), nil)

  def log_out(conn) do
    for key <- [@session_key, @change_key],
        token = get_session(conn, key),
        do: LogOut.run(%{token: token})

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> redirect(to: ~p"/")
  end

  # -------------------------------------------------------------- LiveView
  @doc """
  `live_session` hooks:
  `:mount_current_actor`, `:require_authenticated`, `{:require_permission, permission}`,
  `{:require_any_permission, permissions}`.
  """
  def on_mount(:mount_current_actor, _params, session, socket),
    do: {:cont, mount_current_actor(socket, session)}

  def on_mount(:require_authenticated, _params, session, socket) do
    socket = mount_current_actor(socket, session)

    cond do
      socket.assigns.current_actor.kind == :user ->
        {:cont, socket}

      session[@change_key] ->
        {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/change-password")}

      true ->
        {:halt, deny(socket, "You must log in to access this page.", ~p"/log-in")}
    end
  end

  def on_mount({:require_permission, permission}, params, session, socket),
    do: on_mount({:require_any_permission, [permission]}, params, session, socket)

  def on_mount({:require_any_permission, permissions}, _params, session, socket) do
    socket = mount_current_actor(socket, session)

    cond do
      Enum.any?(permissions, &Authorization.allowed?(socket.assigns.current_actor, &1)) ->
        {:cont, socket}

      socket.assigns.current_actor.kind == :anonymous ->
        {:halt, deny(socket, "You must log in to access this page.", ~p"/log-in")}

      true ->
        {:halt, deny(socket, "You are not allowed to access this page.", ~p"/")}
    end
  end

  @doc """
  A function that reads the actor of this session again, for what asks its permission on every action and not
  only when the page opens (ML4). A closure, so the token is in no assign that could be printed.
  """
  @spec actor_reader(map()) :: (-> Actor.t())
  def actor_reader(session) do
    token = session[@session_key]
    fn -> actor_for(token) end
  end

  defp mount_current_actor(socket, session) do
    Phoenix.Component.assign_new(socket, :current_actor, fn ->
      actor_for(session[@session_key])
    end)
  end

  defp deny(socket, message, to) do
    socket
    |> Phoenix.LiveView.put_flash(:error, message)
    |> Phoenix.LiveView.redirect(to: to)
  end

  defp actor_for(nil), do: Actor.anonymous()

  defp actor_for(token) do
    case FindActorBySessionToken.run(%{token: token}) do
      {:ok, actor} -> actor
      {:error, _} -> Actor.anonymous()
    end
  end
end

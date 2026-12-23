defmodule TejenteWeb.InvitationController do
  @moduledoc """
  The public page of an invitation link (IV2, IV3, mock-up `AdministrarMiembros`, state 7). Anyone with the
  link sees the network and who they would be; joining needs an account: the token waits in the session while
  they sign in or register, then "Unirme" accepts. Unknown, expired, used and revoked links look the same.
  """
  use TejenteWeb, :controller

  alias Tejente.Networks.Memberships.Application.{AcceptInvitation, FindInvitation}
  alias Tejente.Shared.Actor

  def show(conn, %{"token" => token}) do
    case FindInvitation.run(token) do
      {:ok, invitation} ->
        conn
        |> put_session("invitation_token", token)
        |> render(:show,
          invitation: invitation,
          token: token,
          logged_in: conn.assigns.current_actor.kind == :user,
          error: nil,
          page_title: gettext("Invitation")
        )

      {:error, :invalid_invitation} ->
        conn
        |> delete_session("invitation_token")
        |> put_status(:not_found)
        |> render(:invalid, page_title: gettext("Invalid invitation"))
    end
  end

  def accept(conn, %{"token" => token}) do
    actor = conn.assigns.current_actor

    if actor.kind == :user do
      join(conn, token, Actor.principal_id(actor))
    else
      conn |> put_session("invitation_token", token) |> redirect(to: ~p"/log-in")
    end
  end

  defp join(conn, token, user_id) do
    case AcceptInvitation.run(%{user_id: user_id, token: token}) do
      {:ok, %{network: network}} ->
        conn
        |> delete_session("invitation_token")
        |> put_flash(:info, gettext("You are now a member of the network."))
        |> redirect(to: "/n/" <> network)

      {:error, {:already_member, network}} ->
        conn
        |> delete_session("invitation_token")
        |> put_flash(:info, gettext("You were already a member of that network."))
        |> redirect(to: "/n/" <> network)

      # AUTH21: the invitation stays open, for another account
      {:error, :account_not_eligible} ->
        refused(
          conn,
          token,
          gettext(
            "This account has a role on the platform, so it cannot be a member of a network. You need two accounts: sign out and open this link again with a different one."
          )
        )

      {:error, :actor_taken} ->
        conn
        |> put_flash(
          :error,
          gettext("That name is already in use in the network: ask for another invitation.")
        )
        |> redirect(to: ~p"/networks")

      {:error, _} ->
        conn
        |> delete_session("invitation_token")
        |> put_status(:not_found)
        |> render(:invalid, page_title: gettext("Invalid invitation"))
    end
  end

  defp refused(conn, token, error) do
    case FindInvitation.run(token) do
      {:ok, invitation} ->
        conn
        |> put_session("invitation_token", token)
        |> render(:show,
          invitation: invitation,
          token: token,
          logged_in: true,
          error: error,
          page_title: gettext("Invitation")
        )

      {:error, :invalid_invitation} ->
        conn
        |> delete_session("invitation_token")
        |> put_status(:not_found)
        |> render(:invalid, page_title: gettext("Invalid invitation"))
    end
  end
end

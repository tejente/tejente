defmodule TejenteWeb.HomeController do
  @moduledoc """
  The root (AUTH11): the sign-in for visitors, the network picker for signed-in people. There is no
  public page and no way to sign up from here: accounts come from invitations.
  """
  use TejenteWeb, :controller

  def index(conn, _params) do
    if conn.assigns.current_actor.kind == :user do
      redirect(conn, to: ~p"/networks")
    else
      conn
      |> put_view(html: TejenteWeb.UserSessionHTML)
      |> render(:new,
        form: Phoenix.Component.to_form(%{}, as: :user),
        error: nil,
        page_title: gettext("Sign in")
      )
    end
  end
end

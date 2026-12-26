defmodule TejenteWeb.HomeController do
  @moduledoc """
  The root (AUTH11): the sign-in for visitors, the network picker for signed-in people (the onboarding or the
  administration of networks for an instance account, ON3, ON4). There is no
  public page: accounts come from invitations, and from here only while registration is open (OR7).
  """
  use TejenteWeb, :controller

  def index(conn, _params) do
    if conn.assigns.current_actor.kind == :user do
      redirect(conn, to: TejenteWeb.Setup.landing(conn.assigns.current_actor))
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

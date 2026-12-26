defmodule TejenteWeb.LanguageController do
  @moduledoc """
  ON1, UX5: the language selector of the sign-in page, the onboarding and the header of a network. A plain POST (CSRF protected), since only
  a request can write the session; it goes back to where it came from, which may only be a path of this
  application.
  """
  use TejenteWeb, :controller

  alias TejenteWeb.LocalPath

  def update(conn, params) do
    conn
    |> TejenteWeb.Locale.choose(params["locale"])
    |> redirect(to: LocalPath.or_default(params["return_to"], "/"))
  end
end

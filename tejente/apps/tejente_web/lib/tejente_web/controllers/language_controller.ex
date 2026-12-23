defmodule TejenteWeb.LanguageController do
  @moduledoc """
  ON1, UX5: the language selector of the sign-in page, the onboarding and the header of a network. A plain POST (CSRF protected), since only
  a request can write the session; it goes back to where it came from, which may only be a path of this
  application.
  """
  use TejenteWeb, :controller

  def update(conn, params) do
    conn
    |> TejenteWeb.Locale.choose(params["locale"])
    |> redirect(to: local_path(params["return_to"]))
  end

  # one `/` and no more at the start, and no backslash nor control character: browsers read those as `//`
  defp local_path("/" <> rest = path) do
    if String.starts_with?(rest, "/") or path =~ ~r/[\\\x00-\x1F\x7F]/, do: "/", else: path
  end

  defp local_path(_), do: "/"
end

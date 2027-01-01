defmodule TejenteWeb.PasswordFormController do
  @moduledoc """
  Where a LiveView form with a password goes when the script of the page is not running (NX21): it is sent in
  the body, never in the address, and answered by the same page again. Nothing of what was sent is read or
  logged, and nothing is changed.
  """
  use TejenteWeb, :controller

  def back(conn, _params) do
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

    conn
    |> put_status(:see_other)
    |> redirect(to: conn.request_path <> query)
  end
end

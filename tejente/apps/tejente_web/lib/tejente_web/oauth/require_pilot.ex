defmodule TejenteWeb.OAuth.RequirePilot do
  @moduledoc "Without a network in the pilot (O10) the OAuth endpoints do not exist: `404`."
  @behaviour Plug

  import Plug.Conn

  alias TejenteWeb.OAuth.Pilot

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if Pilot.any_enabled?() do
      conn
    else
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(404, ~s({"error":"not_found"}))
      |> halt()
    end
  end
end

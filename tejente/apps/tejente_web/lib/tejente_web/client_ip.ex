defmodule TejenteWeb.ClientIp do
  @moduledoc """
  The address a request comes from, to limit by IP. Behind a proxy the first address of `x-forwarded-for` is
  the person's; it only feeds a rate limit (a client can write that header when no proxy overwrites it).
  """
  import Plug.Conn

  @spec of(Plug.Conn.t()) :: String.t()
  def of(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> forwarded |> String.split(",") |> hd() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end
end

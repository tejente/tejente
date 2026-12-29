defmodule TejenteWeb.ClientIp do
  @moduledoc """
  The address a request comes from, to limit by IP. Behind a proxy the first address of `x-forwarded-for` is
  the person's; it only feeds a rate limit (a client can write that header when no proxy overwrites it).
  """
  import Plug.Conn

  @spec of(Plug.Conn.t()) :: String.t()
  def of(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> first(forwarded)
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  @doc "The same for a LiveView, while it mounts. `nil` when the socket says nothing of it."
  @spec of_socket(Phoenix.LiveView.Socket.t()) :: String.t() | nil
  def of_socket(socket) do
    headers = Phoenix.LiveView.get_connect_info(socket, :x_headers) || []

    case List.keyfind(headers, "x-forwarded-for", 0) do
      {_, forwarded} -> first(forwarded)
      nil -> peer(Phoenix.LiveView.get_connect_info(socket, :peer_data))
    end
  end

  defp first(forwarded), do: forwarded |> String.split(",") |> hd() |> String.trim()

  defp peer(%{address: address}), do: address |> :inet.ntoa() |> to_string()
  defp peer(_), do: nil
end

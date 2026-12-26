defmodule TejenteWeb.McpPlug do
  @moduledoc """
  `/n/:network/mcp` → phantom_mcp. A Phoenix route cannot `forward` to a path with a segment, so
  this plug is the route's "controller": it keeps `conn.path_params["network"]` for
  `TejenteWeb.Mcp.Router.connect/2` and delegates everything to `Phantom.Plug`.

  A `GET` is answered here with 405 (AUTH8, MC32, ADR-123): the library would open an SSE stream on
  which we send nothing and hold a connection per client. It still passes the host and origin checks
  and `TejenteWeb.Mcp.Router.connect/2` first, so it needs the same key as a `POST`.
  """
  @behaviour Plug

  import Plug.Conn

  alias Phantom.Request
  alias TejenteWeb.Mcp.Router

  # the default of `Phantom.Plug`, stated here so the endpoint can answer a larger request itself
  @max_request_size 1_048_576

  @doc "The most bytes an MCP request may announce."
  @spec max_request_size() :: pos_integer()
  def max_request_size, do: @max_request_size

  @impl true
  def init(_action),
    do:
      Phantom.Plug.init(
        router: TejenteWeb.Mcp.Router,
        max_request_size: @max_request_size,
        origins: {TejenteWeb.Mcp.Origins, :allowed?, []},
        hosts: {TejenteWeb.Mcp.Origins, :allowed_host?, []}
      )

  @impl true
  def call(%Plug.Conn{method: "GET"} = conn, opts), do: refuse_get(conn, opts)
  def call(conn, opts), do: Phantom.Plug.call(conn, opts)

  defp refuse_get(conn, opts) do
    origin = conn |> get_req_header("origin") |> List.first()

    cond do
      not Phantom.Plug.valid_host?(conn.host, opts.hosts) ->
        answer(conn, 403, Request.closed("Host not allowed"))

      not Phantom.Plug.valid_origin?(origin, opts) ->
        answer(conn, 403, Request.closed("Origin not allowed"))

      true ->
        conn |> cors(origin) |> authenticate()
    end
  end

  defp authenticate(conn) do
    case Router.connect(Phantom.Session.new(nil, router: Router), conn) do
      {:ok, _session} ->
        answer(conn, 405, Request.not_found("SSE not supported"))

      {:unauthorized, challenge} ->
        conn
        |> put_resp_header("www-authenticate", challenge)
        |> answer(401, Request.closed("Unauthorized"))

      {:forbidden, message} ->
        answer(conn, 403, Request.closed(message))
    end
  end

  # without these a browser of an allowed origin reads a network error instead of the status
  defp cors(conn, nil), do: conn

  defp cors(conn, origin) do
    conn
    |> put_resp_header("access-control-allow-origin", origin)
    |> put_resp_header("access-control-allow-credentials", "true")
  end

  defp answer(conn, status, error) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, JSON.encode!(Request.error(error)))
  end
end

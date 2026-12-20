defmodule TejenteWeb.McpPlug do
  @moduledoc """
  `/n/:network/mcp` → phantom_mcp. A Phoenix route cannot `forward` to a path with a segment, so
  this plug is the route's "controller": it keeps `conn.path_params["network"]` for
  `TejenteWeb.Mcp.Router.connect/2` and delegates everything to `Phantom.Plug`.
  """
  @behaviour Plug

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
  def call(conn, opts), do: Phantom.Plug.call(conn, opts)
end

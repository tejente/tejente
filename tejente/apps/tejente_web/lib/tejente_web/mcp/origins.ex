defmodule TejenteWeb.Mcp.Origins do
  @moduledoc "Origins a browser may call the MCP endpoint from (DNS rebinding barrier, MC3): this endpoint's own, plus `config :tejente_web, :mcp_origins`."

  @doc "Predicate for `Phantom.Plug`'s `:origins` as `{module, function, args}`."
  @spec allowed?(String.t()) :: boolean()
  def allowed?(origin) do
    origin in [
      TejenteWeb.Endpoint.url()
      | Application.get_env(:tejente_web, :mcp_origins, [])
    ]
  end

  @doc "Predicate for `Phantom.Plug`'s `:hosts`: this endpoint's host, plus `config :tejente_web, :mcp_hosts` (and localhost in dev and test)."
  @spec allowed_host?(String.t()) :: boolean()
  def allowed_host?(host) do
    own = TejenteWeb.Endpoint.host()

    host in [
      own | Application.get_env(:tejente_web, :mcp_hosts, ["localhost", "127.0.0.1"])
    ]
  end
end

defmodule TejenteWeb.ApiAuth do
  @moduledoc """
  Plug for machine clients (scripts, CI, MCP servers over HTTP): reads
  `Authorization: Bearer ak_…` and assigns `:current_actor` (an `:agent` acting
  on behalf of the key's owner). No header → anonymous (public reads still work;
  commands answer 401). A present but invalid key → 401 immediately.

  Mount any HTTP transport behind the same pipeline to identify agents, e.g. an
  MCP endpoint: `forward "/mcp", MyMcpPlug` inside a scope that pipes through `:api`;
  its tools call use cases with `conn.assigns.current_actor`.
  """
  @behaviour Plug

  import Plug.Conn

  alias Tejente.Accounts.ApiKeys.Application.FindActorByApiKey
  alias Tejente.Shared.Actor
  alias TejenteWeb.OAuth.{Bearer, Pilot}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case get_req_header(conn, "authorization") do
      [] ->
        assign(conn, :current_actor, Actor.anonymous())

      ["Bearer " <> token] ->
        bearer(conn, String.trim(token))

      _ ->
        unauthorized(conn)
    end
  end

  # One door, two issuers: `ak_…` is an API key; anything else is looked up as an OAuth access token,
  # which only the MCP of a pilot network accepts (request 12).
  defp bearer(conn, "ak_" <> _ = token) do
    case FindActorByApiKey.run(%{token: token}) do
      {:ok, actor} -> assign(conn, :current_actor, actor)
      {:error, _} -> unauthorized(conn)
    end
  end

  defp bearer(conn, token) do
    case Bearer.actor(token, conn.path_params["network"]) do
      {:ok, actor} -> assign(conn, :current_actor, actor)
      {:error, :wrong_network} -> forbidden(conn)
      {:error, :invalid_token} -> unauthorized(conn)
    end
  end

  @doc "The challenge of a 401: where to find out how to get a token, when the network accepts OAuth."
  def challenge(network) do
    if Pilot.enabled?(network) do
      ~s(Bearer realm="api", resource_metadata="#{Pilot.issuer()}/.well-known/oauth-protected-resource/n/#{network}/mcp")
    else
      ~s(Bearer realm="api")
    end
  end

  defp forbidden(conn) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(403, Jason.encode!(%{errors: %{base: ["this token is for another network"]}}))
    |> halt()
  end

  @doc "401 with a `WWW-Authenticate` challenge (also used for anonymous commands)."
  def unauthorized(conn) do
    conn
    |> put_resp_header("www-authenticate", challenge(conn.path_params["network"]))
    |> put_resp_content_type("application/json")
    |> send_resp(401, Jason.encode!(%{errors: %{base: ["missing or invalid API key"]}}))
    |> halt()
  end
end

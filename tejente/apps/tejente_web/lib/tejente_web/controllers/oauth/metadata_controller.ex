defmodule TejenteWeb.OAuth.MetadataController do
  @moduledoc """
  Discovery of the OAuth door (O3, OA1, request 12): one authorization server for the instance and, for each
  pilot network, the metadata of its MCP as a protected resource (RFC 9728) with its own `resource`.
  """
  use TejenteWeb, :controller

  alias TejenteWeb.OAuth.Pilot

  def authorization_server(conn, _params) do
    issuer = Pilot.issuer()

    json(conn, %{
      issuer: issuer,
      authorization_endpoint: issuer <> "/oauth/authorize",
      token_endpoint: issuer <> "/oauth/token",
      registration_endpoint: issuer <> "/oauth/register",
      revocation_endpoint: issuer <> "/oauth/revoke",
      response_types_supported: ["code"],
      grant_types_supported: ["authorization_code", "refresh_token"],
      code_challenge_methods_supported: ["S256"],
      token_endpoint_auth_methods_supported: ["none"],
      scopes_supported: Pilot.scopes()
    })
  end

  def protected_resource(conn, %{"network" => network}) do
    if Pilot.enabled?(network) do
      json(conn, %{
        resource: Pilot.resource(network),
        authorization_servers: [Pilot.issuer()],
        scopes_supported: Pilot.scopes(),
        bearer_methods_supported: ["header"],
        resource_name: "Red #{network} de Tejente"
      })
    else
      conn |> put_status(404) |> json(%{error: "not_found"})
    end
  end
end

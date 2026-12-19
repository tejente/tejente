defmodule TejenteWeb.OAuth.RegistrationController do
  @moduledoc "Dynamic client registration (RFC 7591, request 12): public clients, PKCE, no secret."
  use TejenteWeb, :controller

  alias TejenteWeb.OAuth.Clients

  def create(conn, params) do
    case Clients.register(params) do
      {:ok, %{client: client, uris: uris}} ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> put_status(201)
        |> json(%{
          client_id: client.id,
          client_id_issued_at: System.os_time(:second),
          client_name: client.name,
          redirect_uris: uris,
          grant_types: ["authorization_code", "refresh_token"],
          response_types: ["code"],
          token_endpoint_auth_method: "none"
        })

      {:error, "temporarily_unavailable" = error, description} ->
        conn |> put_status(429) |> json(%{error: error, error_description: description})

      {:error, error, description} ->
        conn |> put_status(400) |> json(%{error: error, error_description: description})
    end
  end
end

defmodule TejenteWeb.OAuth.TokenController do
  @moduledoc """
  The token and revocation endpoints (OA6, request 12). Only authorization code (with the PKCE verifier) and
  refresh token are accepted; the client is public. Boruta does the rest.
  """
  use TejenteWeb, :controller

  alias TejenteWeb.OAuth.Callbacks

  @grants ["authorization_code", "refresh_token"]

  def token(conn, %{"grant_type" => grant} = _params) when grant in @grants do
    Boruta.Oauth.token(conn, Callbacks)
  end

  def token(conn, _params) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_status(400)
    |> json(%{
      error: "unsupported_grant_type",
      error_description: "grant_type is authorization_code or refresh_token"
    })
  end

  def revoke(conn, _params), do: Boruta.Oauth.revoke(conn, Callbacks)
end

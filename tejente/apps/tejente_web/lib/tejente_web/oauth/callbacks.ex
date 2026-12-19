defmodule TejenteWeb.OAuth.Callbacks do
  @moduledoc """
  What Boruta calls when it has an answer (request 12). The token endpoint answers JSON with no cache; the
  authorization endpoint redirects to the client with the code or the error; revoking answers 200.
  Boruta's error text is the one it gives; nothing here adds a token or a PIN to a log.
  """
  @behaviour Boruta.Oauth.Application

  import Plug.Conn
  import Phoenix.Controller, only: [json: 2, redirect: 2]

  alias Boruta.Oauth.{AuthorizeResponse, Error, TokenResponse}

  @impl true
  def token_success(conn, %TokenResponse{} = response) do
    conn
    |> no_store()
    |> json(%{
      token_type: "Bearer",
      access_token: response.access_token,
      expires_in: response.expires_in,
      refresh_token: response.refresh_token,
      scope: response.token && response.token.scope
    })
  end

  @impl true
  def token_error(conn, %Error{} = error), do: error_json(conn, error)

  @impl true
  def authorize_success(conn, %AuthorizeResponse{type: :code} = response) do
    redirect(conn,
      external: add_query(response.redirect_uri, code: response.code, state: response.state)
    )
  end

  def authorize_success(conn, _other),
    do: conn |> put_status(400) |> json(%{error: "invalid_request"})

  @impl true
  def authorize_error(conn, %Error{redirect_uri: uri} = error)
      when is_binary(uri) and uri != "" do
    redirect(conn,
      external:
        add_query(uri,
          error: error.error,
          error_description: error.error_description,
          state: error.state
        )
    )
  end

  def authorize_error(conn, %Error{} = error), do: error_json(conn, error)

  @impl true
  def preauthorize_success(conn, _response),
    do: conn |> put_status(400) |> json(%{error: "invalid_request"})

  @impl true
  def preauthorize_error(conn, %Error{} = error), do: error_json(conn, error)

  @impl true
  def introspect_success(conn, _response),
    do: conn |> put_status(404) |> json(%{error: "not_found"})

  @impl true
  def introspect_error(conn, %Error{} = error), do: error_json(conn, error)

  @impl true
  def revoke_success(conn), do: conn |> no_store() |> send_resp(200, "")

  @impl true
  def revoke_error(conn, %Error{} = error), do: error_json(conn, error)

  defp error_json(conn, %Error{} = error) do
    conn
    |> no_store()
    |> put_status(status(error.status))
    |> json(%{error: error.error, error_description: error.error_description})
  end

  defp status(:unauthorized), do: 401
  defp status(:internal_server_error), do: 500
  defp status(_), do: 400

  defp no_store(conn) do
    conn |> put_resp_header("cache-control", "no-store") |> put_resp_header("pragma", "no-cache")
  end

  @doc "Adds query parameters to an address, leaving out the empty ones."
  def add_query(uri, params) do
    params = for {k, v} <- params, v not in [nil, ""], into: %{}, do: {to_string(k), to_string(v)}
    parsed = URI.parse(uri)
    query = URI.decode_query(parsed.query || "") |> Map.merge(params)
    URI.to_string(%{parsed | query: URI.encode_query(query)})
  end
end

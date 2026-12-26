defmodule TejenteWeb.OAuth.Clients do
  @moduledoc """
  Dynamic registration of the clients (RFC 7591, request 12): an MCP client registers itself, public and with
  PKCE, for the authorization code and refresh grants only. The redirect addresses it gives are the only
  ones the authorization page will ever send a code to. The row also carries `revoke`, which is not a grant
  it may ask for: Boruta requires it at `/oauth/revoke` (OA10).
  """
  @max_redirects 5
  @max_name 120

  @doc "Registers a client from the metadata it sent."
  @spec register(map()) :: {:ok, map()} | {:error, String.t(), String.t()}
  def register(params) do
    with :ok <- room(),
         {:ok, uris} <- redirect_uris(params["redirect_uris"]),
         :ok <- grant_types(params["grant_types"]),
         :ok <- auth_method(params["token_endpoint_auth_method"]),
         {:ok, client} <-
           Boruta.Ecto.Admin.create_client(%{
             name: name(params["client_name"]),
             redirect_uris: uris,
             pkce: true,
             confidential: false,
             public_refresh_token: true,
             public_revoke: true,
             authorize_scope: false,
             supported_grant_types: ["authorization_code", "refresh_token", "revoke"],
             access_token_ttl: 3600,
             authorization_code_ttl: 60,
             refresh_token_ttl: 2_592_000
           }) do
      {:ok, %{client: client, uris: uris}}
    else
      {:error, _changeset} ->
        {:error, "invalid_client_metadata", "The client could not be registered"}

      {:error, error, description} ->
        {:error, error, description}
    end
  end

  defp room do
    if Tejente.Accounts.OAuth.RegistrationLimit.allow?(),
      do: :ok,
      else:
        {:error, "temporarily_unavailable",
         "Too many clients registered in the last hour: try later"}
  end

  @doc "The name a client gave itself, trimmed and cut; it is shown as self-declared and never trusted."
  @spec name(term()) :: String.t()
  def name(value) when is_binary(value) do
    case value |> String.trim() |> String.slice(0, @max_name) do
      "" -> "Agente sin nombre"
      name -> name
    end
  end

  def name(_value), do: "Agente sin nombre"

  defp redirect_uris(uris) when is_list(uris) and uris != [] and length(uris) <= @max_redirects do
    if Enum.all?(uris, &redirect_uri?/1),
      do: {:ok, Enum.uniq(uris)},
      else: {:error, "invalid_redirect_uri", "A redirect address is not allowed"}
  end

  defp redirect_uris(_uris),
    do:
      {:error, "invalid_redirect_uri",
       "redirect_uris is a list of 1 to #{@max_redirects} addresses"}

  @doc """
  Whether a redirect address is acceptable: `https`, `http` on the loopback of the person's own
  machine, or the private scheme of a desktop app; never `javascript:`, `data:` and the like, never
  with a fragment, never with credentials.
  """
  def redirect_uri?(uri) when is_binary(uri) do
    case URI.parse(uri) do
      %URI{scheme: "https", host: host, fragment: nil, userinfo: nil}
      when is_binary(host) and host != "" ->
        true

      %URI{scheme: "http", host: host, fragment: nil, userinfo: nil}
      when host in ["localhost", "127.0.0.1", "[::1]", "::1"] ->
        true

      %URI{scheme: scheme, fragment: nil, userinfo: nil}
      when is_binary(scheme) and
             scheme not in [
               "http",
               "https",
               "javascript",
               "data",
               "file",
               "vbscript",
               "blob",
               "about"
             ] ->
        Regex.match?(~r/^[a-z][a-z0-9+.-]*$/, scheme) and String.contains?(uri, "://")

      _ ->
        false
    end
  end

  def redirect_uri?(_uri), do: false

  defp grant_types(nil), do: :ok

  defp grant_types(types) when is_list(types) do
    if Enum.all?(types, &(&1 in ["authorization_code", "refresh_token"])),
      do: :ok,
      else:
        {:error, "invalid_client_metadata",
         "Only authorization_code and refresh_token are supported"}
  end

  defp grant_types(_types), do: {:error, "invalid_client_metadata", "grant_types is a list"}

  defp auth_method(nil), do: :ok
  defp auth_method("none"), do: :ok

  defp auth_method(_method),
    do:
      {:error, "invalid_client_metadata",
       "Only public clients (token_endpoint_auth_method none) are supported"}
end

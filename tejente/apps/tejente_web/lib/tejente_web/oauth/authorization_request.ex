defmodule TejenteWeb.OAuth.AuthorizationRequest do
  @moduledoc """
  Checks an authorization request before anybody is asked anything (request 12). A request whose client or
  redirect address cannot be trusted gets a page and no redirect; any other flaw goes back to the client
  as an OAuth error. Authorization code with PKCE S256 only; the network is the `resource` (RFC 8707).
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.OAuth.{Clients, Pilot}

  @type t :: %{
          client_id: String.t(),
          client_name: String.t(),
          redirect_uri: String.t(),
          code_challenge: String.t(),
          state: String.t() | nil,
          scopes: [String.t()],
          network: String.t()
        }

  @spec validate(map()) ::
          {:ok, t()}
          | {:page, String.t()}
          | {:redirect, String.t(), String.t(), String.t(), String.t() | nil}
  def validate(params) do
    with {:ok, client} <- client(params["client_id"]),
         :ok <- redirect_uri(client, params["redirect_uri"]) do
      checked(client, params)
    end
  end

  defp client(id) when is_binary(id) do
    case safe_client(id) do
      nil ->
        {:page, gettext("We do not know this agent. Go back to its application and start again.")}

      client ->
        {:ok, client}
    end
  end

  defp client(_id),
    do: {:page, gettext("The agent is missing. Go back to its application and start again.")}

  defp safe_client(id) do
    if Regex.match?(~r/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i, id),
      do: Boruta.ClientsAdapter.get_client(id)
  rescue
    _ -> nil
  else
    %Boruta.Oauth.Client{} = client -> client
    _ -> nil
  end

  defp redirect_uri(client, uri) do
    if uri in client.redirect_uris,
      do: :ok,
      else: {:page, gettext("The return address is not one of those this agent registered.")}
  end

  defp checked(client, params) do
    uri = params["redirect_uri"]
    state = params["state"]

    with :ok <- response_type(params["response_type"]),
         :ok <- challenge(params["code_challenge"], params["code_challenge_method"]),
         {:ok, network} <- network(params["resource"]),
         {:ok, scopes} <- scopes(params["scope"]) do
      {:ok,
       %{
         client_id: client.id,
         client_name: Clients.name(client.name),
         redirect_uri: uri,
         code_challenge: params["code_challenge"],
         state: state,
         scopes: scopes,
         network: network
       }}
    else
      {:error, error, description} -> {:redirect, uri, error, description, state}
    end
  end

  defp response_type("code"), do: :ok

  defp response_type(_),
    do: {:error, "unsupported_response_type", "Only response_type=code is supported"}

  defp challenge(challenge, "S256") when is_binary(challenge) and byte_size(challenge) >= 43,
    do: :ok

  defp challenge(_challenge, _method),
    do: {:error, "invalid_request", "PKCE with code_challenge_method S256 is required"}

  defp network(resource) do
    case Pilot.network_of(resource) do
      {:ok, network} ->
        {:ok, network}

      :error ->
        {:error, "invalid_target",
         "resource must be the MCP address of a network that accepts OAuth"}
    end
  end

  # No scope asked is `read`; the network scope is never the client's to ask for.
  defp scopes(nil), do: {:ok, ["read"]}
  defp scopes(""), do: {:ok, ["read"]}

  defp scopes(scope) when is_binary(scope) do
    asked = scope |> String.split(" ", trim: true) |> Enum.uniq()

    if asked != [] and Enum.all?(asked, &(&1 in Pilot.scopes())),
      do: {:ok, asked},
      else: {:error, "invalid_scope", "Scopes are #{Enum.join(Pilot.scopes(), ", ")}"}
  end

  defp scopes(_scope), do: {:error, "invalid_scope", "scope is a space separated list"}
end

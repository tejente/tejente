defmodule TejenteWeb.OAuth.Bearer do
  @moduledoc """
  The second issuer of the one door (O1, OA5, OA7, request 12): an OAuth access token presented to the MCP
  of a network. It must be valid and unexpired for Boruta, belong to a network of the pilot and carry the
  scope that binds it to **this** network (`net:<slug>`); the connection behind it must still be live; and
  it ends as the same agent actor an API key makes, with the scopes' capabilities capped by the owner.

  `{:error, :wrong_network}` is a valid token that is for another network (`403`); any other failure is
  `{:error, :invalid_token}` (`401`), with the same face whatever the reason.
  """
  alias Boruta.Oauth.Authorization.AccessToken
  alias Tejente.Accounts.OAuth.FindActorByToken
  alias TejenteWeb.ApiKeyProfiles
  alias TejenteWeb.OAuth.Pilot

  @spec actor(String.t(), String.t() | nil) ::
          {:ok, Tejente.Shared.Actor.t()} | {:error, :invalid_token | :wrong_network}
  def actor(token, network) when is_binary(network) do
    with true <- Pilot.enabled?(network),
         {:ok, %{sub: sub, scope: scope, client: client}} <- AccessToken.authorize(value: token),
         scopes = String.split(scope || "", " ", trim: true),
         :ok <- audience(scopes, network),
         {:ok, actor} <-
           FindActorByToken.run(%{
             user_id: sub,
             network: network,
             client_id: client.id,
             client_name: client.name,
             permissions: ApiKeyProfiles.for_scopes(scopes),
             full: ApiKeyProfiles.full_scope?(scopes)
           }) do
      {:ok, actor}
    else
      {:error, :wrong_network} -> {:error, :wrong_network}
      _ -> {:error, :invalid_token}
    end
  end

  # OAuth is only the door of the MCP of a network; anywhere else a bearer is not a token of ours.
  def actor(_token, _network), do: {:error, :invalid_token}

  defp audience(scopes, network) do
    cond do
      Pilot.net_scope(network) in scopes -> :ok
      Enum.any?(scopes, &String.starts_with?(&1, "net:")) -> {:error, :wrong_network}
      true -> {:error, :invalid_token}
    end
  end
end

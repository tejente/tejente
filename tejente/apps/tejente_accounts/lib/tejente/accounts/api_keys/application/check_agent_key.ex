defmodule Tejente.Accounts.ApiKeys.Application.CheckAgentKey do
  @moduledoc """
  MC18: whether the key behind an earlier authentication is still alive, asked by its id and not by
  its secret (the listen token carries no secret). Internal: only the system actor runs it.

  `input`: `actor`, `key_id`, `owner_id`, `network`. Returns the agent actor the key is now, with
  the permissions its owner's current roles leave it. Every failure is `:invalid_api_key`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.{FindActorByApiKey, Permissions}
  alias Tejente.Accounts.ApiKeys.Domain.{ApiKey, ApiKeyId}

  @permission Permissions.fetch!("accounts.api_key.check")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission) do
      check(input, deps)
    end
  end

  defp check(input, deps) do
    %{owner_id: owner_id, network: network} = input

    with {:ok, id} <- ApiKeyId.new(input[:key_id]),
         %ApiKey{network_id: ^network, owner_id: %{value: ^owner_id}} = key <-
           deps.repository.search(id),
         true <- ApiKey.active?(key, deps.clock.utc_now()),
         %{} = owner <- deps.users.search(key.owner_id) do
      {:ok, FindActorByApiKey.actor(key, owner)}
    else
      _ -> {:error, :invalid_api_key}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end

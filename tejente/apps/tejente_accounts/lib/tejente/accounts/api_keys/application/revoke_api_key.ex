defmodule Tejente.Accounts.ApiKeys.Application.RevokeApiKey do
  @moduledoc "AUTH6: the owner (or whoever holds `accounts.api_key.revoke_any`) revokes a key."
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.Permissions
  alias Tejente.Accounts.ApiKeys.Domain.{ApiKey, ApiKeyId}
  alias Tejente.Shared.{Actor, Authorization}

  @revoke_any Permissions.fetch!("accounts.api_key.revoke_any")

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: kind} = actor when kind in [:user, :system] <- input[:actor] || :anonymous,
         {:ok, id} <- ApiKeyId.new(input[:id]) do
      deps.transaction.run(fn -> revoke(deps, actor, id) end)
    else
      {:error, _} = error -> error
      _ -> {:error, {:forbidden, @revoke_any}}
    end
  end

  defp revoke(deps, actor, id) do
    with {:ok, key} <- find(deps, id),
         :ok <- may_revoke(actor, key) do
      {key, events} = ApiKey.revoke(key, deps.clock.utc_now())
      Tejente.Shared.UseCase.save_and_publish(deps, key, events)
    end
  end

  defp may_revoke(actor, key) do
    if Authorization.allowed?(actor, @revoke_any),
      do: :ok,
      else: ApiKey.ensure_owner(key, actor.id)
  end

  defp find(deps, id) do
    case deps.repository.search(id) do
      nil -> {:error, {:not_found, ApiKey, id.value}}
      key -> {:ok, key}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end

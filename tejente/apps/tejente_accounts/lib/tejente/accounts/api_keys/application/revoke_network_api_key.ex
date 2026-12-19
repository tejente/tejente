defmodule Tejente.Accounts.ApiKeys.Application.RevokeNetworkApiKey do
  @moduledoc """
  AG2: the admin of a network revokes one key **of that network** by its id. `input`: `actor` (holding
  `accounts.api_key.manage_network`), `network`, `id` and `log` (see `NetworkAdminActed.new/5`). A key of another network is `{:error, {:not_found, ...}}`,
  exactly as an unknown one. Revoking records who did it (`AgentRevokedByAdmin`, ids only); revoking twice is harmless
  and records nothing more.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.Permissions
  alias Tejente.Accounts.ApiKeys.Domain.{ApiKey, ApiKeyId}
  alias Tejente.AccountsContracts.{AgentRevokedByAdmin, NetworkAdminActed}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("accounts.api_key.manage_network")

  @impl true
  def run(input, deps \\ deps()) do
    actor = input[:actor]

    with :ok <- Authorization.authorize(actor, @permission),
         {:ok, id} <- ApiKeyId.new(input[:id]) do
      deps.transaction.run(fn -> revoke(deps, actor, input, id) end)
    end
  end

  defp revoke(deps, actor, %{network: network} = input, id) do
    case deps.repository.search(id) do
      %ApiKey{network_id: ^network} = key when is_binary(network) ->
        now = deps.clock.utc_now()
        {revoked, events} = ApiKey.revoke(key, now)

        Tejente.Shared.UseCase.save_and_publish(
          deps,
          revoked,
          events ++ record(events, key, actor, input[:log] || %{}, now)
        )

      _ ->
        {:error, {:not_found, ApiKey, id.value}}
    end
  end

  defp record([], _key, _actor, _log, _now), do: []

  defp record(_events, key, actor, log, now) do
    [
      %AgentRevokedByAdmin{
        kind: "api_key",
        agent_id: key.id.value,
        owner_id: key.owner_id.value,
        network_id: key.network_id,
        revoked_by: actor.id
      },
      NetworkAdminActed.new(actor, "agent.revoked", key.network_id, log, %{
        user_id: key.owner_id.value,
        detail: %{"agentId" => key.id.value, "agentKind" => "key"},
        at: now
      })
    ]
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end

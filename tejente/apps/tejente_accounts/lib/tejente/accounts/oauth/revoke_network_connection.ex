defmodule Tejente.Accounts.OAuth.RevokeNetworkConnection do
  @moduledoc """
  AG3: the admin of a network revokes one OAuth connection **of that network** by its id. `input`: `actor`
  (holding `accounts.connection.manage_network`), `network`, `id` and `log` (see `NetworkAdminActed.new/5`). A connection of another network, or an unknown
  one, is `{:error, :not_found}`.

  As `RevokeConnection`, it closes every live connection of that agent for that person in that network and all
  its tokens, so it stops entering at once; the person's other networks and agents are not touched. It records who
  did it (`AgentRevokedByAdmin`, ids only, in the same transaction); revoking twice is harmless.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.OAuth.Permissions
  alias Tejente.AccountsContracts.{AgentRevokedByAdmin, NetworkAdminActed}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("accounts.connection.manage_network")

  @impl true
  def run(input, deps \\ deps()) do
    actor = input[:actor]

    with :ok <- Authorization.authorize(actor, @permission),
         %{} = connection <-
           deps.repository.get_network_connection(input[:id], input[:network]) ||
             {:error, :not_found} do
      deps.transaction.run(fn -> revoke(deps, actor, connection, input[:log] || %{}) end)
    end
  end

  defp revoke(deps, actor, connection, log) do
    user = connection.user_id
    network = connection.network_id

    now = deps.clock.utc_now()
    live? = deps.repository.revoke_connections(user, network, connection.client_id, now) > 0

    deps.tokens.revoke_all(connection.client_id, user, network)

    with :ok <- publish(deps, live?, connection, actor, {log, now}) do
      {:ok, %{network: network, client_name: connection.client_name}}
    end
  end

  defp publish(_deps, false, _connection, _actor, _log), do: :ok

  defp publish(deps, true, connection, actor, {log, now}) do
    deps.event_bus.publish([
      %AgentRevokedByAdmin{
        kind: "connection",
        agent_id: connection.id,
        owner_id: connection.user_id,
        network_id: connection.network_id,
        revoked_by: actor.id
      },
      NetworkAdminActed.new(actor, "agent.revoked", connection.network_id, log, %{
        user_id: connection.user_id,
        detail: %{"agentId" => connection.id, "agentKind" => "connection"},
        at: now
      })
    ])
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end

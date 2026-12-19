defmodule Tejente.Accounts.OAuth.NetworkConnectionsTest do
  # AG1, AG3, AG4: the admin of a network lists and revokes the OAuth connections of that network.
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.OAuth.{
    CheckConnection,
    EctoRepository,
    ListNetworkConnections,
    RecordConnection,
    RevokeNetworkConnection
  }

  alias Tejente.AccountsContracts.AgentRevokedByAdmin
  alias Tejente.Shared.Actor

  @user "7c1f1a52-8e44-4f56-a04e-2b0f6a0c9a11"
  @other "0a9b3c2d-1e4f-4a6b-8c7d-5e6f7a8b9c0d"
  @admin_id "7777aaaa-0000-4000-8000-000000000001"

  defmodule Clock do
    @moduledoc false
    def utc_now, do: ~U[2026-12-15 12:00:00.000000Z]
  end

  defmodule Tokens do
    @moduledoc false
    def revoke_all(client, user, network) do
      send(self(), {:tokens_revoked, client, user, network})
      1
    end
  end

  defp deps do
    %{
      repository: EctoRepository,
      clock: Clock,
      tokens: Tokens,
      event_bus: Tejente.EventBus.InMemory,
      transaction: Tejente.Shared.InMemoryTransaction
    }
  end

  defp admin, do: Actor.user(@admin_id, ["accounts.connection.manage_network"])

  defp connect(user, network, client) do
    {:ok, %{id: id}} =
      RecordConnection.run(
        %{
          user_id: user,
          network: network,
          client_id: client,
          client_name: client,
          scopes: ["read"]
        },
        deps()
      )

    id
  end

  test "AG1 lists the live connections of the network with their owner, and not those of another" do
    mine = connect(@user, "acme", "muse")
    _elsewhere = connect(@user, "globex", "codex")
    gone = connect(@other, "acme", "old")
    EctoRepository.revoke_connections(@other, "acme", "old", Clock.utc_now())
    _ = gone

    assert {:ok, [listed]} =
             ListNetworkConnections.run(%{actor: admin(), network: "acme"}, deps())

    assert listed.id == mine
    assert listed.user_id == @user
    assert listed.client_name == "muse"
    assert listed.scopes == ["read"]
    assert %DateTime{} = listed.inserted_at
    assert listed.last_used_at == nil
  end

  test "AG1 needs the permission" do
    assert {:error, {:forbidden, "accounts.connection.manage_network"}} =
             ListNetworkConnections.run(%{actor: Actor.user(@user, []), network: "acme"}, deps())
  end

  test "AG3 revokes a connection of the network: it stops entering and who revoked it is recorded" do
    id = connect(@user, "acme", "muse")
    keep = connect(@user, "globex", "muse")

    assert {:ok, _} =
             CheckConnection.run(%{connection_id: id, user_id: @user, network: "acme"}, deps())

    assert {:ok, %{client_name: "muse"}} =
             RevokeNetworkConnection.run(%{actor: admin(), network: "acme", id: id}, deps())

    assert {:error, :invalid_token} =
             CheckConnection.run(%{connection_id: id, user_id: @user, network: "acme"}, deps())

    assert {:ok, _} =
             CheckConnection.run(
               %{connection_id: keep, user_id: @user, network: "globex"},
               deps()
             )

    assert_received {:tokens_revoked, "muse", @user, "acme"}
    refute_received {:tokens_revoked, _, _, "globex"}

    assert [
             %AgentRevokedByAdmin{
               kind: "connection",
               agent_id: ^id,
               owner_id: @user,
               network_id: "acme",
               revoked_by: @admin_id
             }
           ] =
             Enum.filter(
               Tejente.EventBus.InMemory.published(),
               &match?(%AgentRevokedByAdmin{}, &1)
             )
  end

  test "AG3 a connection of another network is not found, and a non-admin is refused" do
    id = connect(@user, "acme", "muse")

    assert {:error, :not_found} =
             RevokeNetworkConnection.run(%{actor: admin(), network: "globex", id: id}, deps())

    assert {:error, :not_found} =
             RevokeNetworkConnection.run(%{actor: admin(), network: "acme", id: "nope"}, deps())

    assert {:error, {:forbidden, "accounts.connection.manage_network"}} =
             RevokeNetworkConnection.run(
               %{actor: Actor.user(@user, []), network: "acme", id: id},
               deps()
             )

    assert {:ok, _} =
             CheckConnection.run(%{connection_id: id, user_id: @user, network: "acme"}, deps())
  end
end

defmodule Tejente.Accounts.OAuth.RevokeUserConnectionsTest do
  # AUTH15: a reset may also disconnect the agents of the person, in every network.
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.OAuth.{EctoRepository, RecordConnection, RevokeUserConnections}
  alias Tejente.Shared.Actor

  @user "7c1f1a52-8e44-4f56-a04e-2b0f6a0c9a11"
  @other "0a9b3c2d-1e4f-4a6b-8c7d-5e6f7a8b9c0d"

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

  defp deps, do: %{repository: EctoRepository, clock: Clock, tokens: Tokens}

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

  test "AUTH15 revokes every live agent of the person in every network, and nobody else's" do
    connect(@user, "acme", "muse")
    connect(@user, "globex", "codex")
    theirs = connect(@other, "acme", "muse")

    actor = Actor.user("7777aaaa-0000-4000-8000-000000000001", ["accounts.user.reset_password"])

    assert {:ok, 2} = RevokeUserConnections.run(%{actor: actor, user_id: @user}, deps())

    assert_received {:tokens_revoked, "muse", @user, "acme"}
    assert_received {:tokens_revoked, "codex", @user, "globex"}
    refute_received {:tokens_revoked, _, @other, _}

    for network <- ["acme", "globex"],
        c <- EctoRepository.list_connections(@user, network),
        do: assert(c.revoked_at)

    assert [%{id: ^theirs, revoked_at: nil}] = EctoRepository.list_connections(@other, "acme")

    assert {:ok, 0} = RevokeUserConnections.run(%{actor: actor, user_id: @user}, deps())
  end

  test "AUTH15 needs one of the reset permissions" do
    assert {:error, {:forbidden, "accounts.user.reset_password"}} =
             RevokeUserConnections.run(%{actor: Actor.user(@other, []), user_id: @user}, deps())

    # AUTH22: the permission that reset anybody is gone and opens nothing
    assert {:error, {:forbidden, "accounts.user.reset_password"}} =
             RevokeUserConnections.run(
               %{actor: Actor.user(@other, ["accounts.user.reset_password_any"]), user_id: @user},
               deps()
             )
  end
end

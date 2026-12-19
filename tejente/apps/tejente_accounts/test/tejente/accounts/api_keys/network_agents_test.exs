defmodule Tejente.Accounts.ApiKeys.NetworkAgentsTest do
  # AG1, AG2, AG4: the admin of a network lists and revokes the keys of that network.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.ApiKeys.Application.{
    CreateApiKey,
    FindActorByApiKey,
    ListNetworkApiKeys,
    RevokeNetworkApiKey
  }

  alias Tejente.Accounts.Test.{Deps, Generators, Mothers}
  alias Tejente.AccountsContracts.{AgentRevokedByAdmin, ApiKeyRevoked}
  alias Tejente.Shared.Actor

  setup do
    users = Deps.users()
    deps = Deps.api_keys()
    owner = Mothers.registered_user([], users)
    admin = Actor.user(Generators.random_uuid(), ["accounts.api_key.manage_network"])
    {:ok, deps: deps, owner: owner, admin: admin}
  end

  defp key(owner, deps, network, name, extra \\ []) do
    {:ok, created} =
      CreateApiKey.run(
        %{
          id: Generators.random_uuid(),
          name: name,
          permissions: ["ops.outbox.manage"],
          network: network,
          actor: Actor.user(owner.id, ["ops.outbox.manage"])
        }
        |> Map.merge(Map.new(extra)),
        deps
      )

    created
  end

  test "AG1 lists the live keys of the network with their owner, and not those of another", ctx do
    a = key(ctx.owner, ctx.deps, "acme", "Claude laptop")
    _other = key(ctx.owner, ctx.deps, "globex", "Elsewhere")
    revoked = key(ctx.owner, ctx.deps, "acme", "Old")

    :ok =
      Tejente.Accounts.ApiKeys.Application.RevokeApiKey.run(
        %{id: revoked.id, actor: Actor.user(ctx.owner.id, [])},
        ctx.deps
      )

    assert {:ok, [listed]} =
             ListNetworkApiKeys.run(%{actor: ctx.admin, network: "acme"}, ctx.deps)

    assert listed.id == a.id
    assert listed.owner_id == ctx.owner.id
    assert listed.name == "Claude laptop"
    assert listed.network_id == "acme"
    refute Map.has_key?(listed, :secret_hash)
    refute inspect(listed) =~ a.token
  end

  test "AG1 needs the permission", ctx do
    assert {:error, {:forbidden, "accounts.api_key.manage_network"}} =
             ListNetworkApiKeys.run(
               %{actor: Actor.user(ctx.owner.id, []), network: "acme"},
               ctx.deps
             )

    assert {:error, {:forbidden, _}} =
             ListNetworkApiKeys.run(%{actor: Actor.anonymous(), network: "acme"}, ctx.deps)
  end

  test "AG2 revokes a key of the network: it stops entering and who revoked it is recorded",
       ctx do
    created = key(ctx.owner, ctx.deps, "acme", "Claude laptop")
    assert {:ok, _} = FindActorByApiKey.run(%{token: created.token}, ctx.deps)

    assert :ok =
             RevokeNetworkApiKey.run(
               %{actor: ctx.admin, network: "acme", id: created.id},
               ctx.deps
             )

    assert {:error, :invalid_api_key} = FindActorByApiKey.run(%{token: created.token}, ctx.deps)
    assert {:ok, []} = ListNetworkApiKeys.run(%{actor: ctx.admin, network: "acme"}, ctx.deps)

    published = Tejente.EventBus.InMemory.published()
    id = created.id
    owner_id = ctx.owner.id
    admin_id = ctx.admin.id

    assert [%ApiKeyRevoked{api_key_id: ^id}] =
             Enum.filter(published, &match?(%ApiKeyRevoked{}, &1))

    assert [
             %AgentRevokedByAdmin{
               kind: "api_key",
               agent_id: ^id,
               owner_id: ^owner_id,
               network_id: "acme",
               revoked_by: ^admin_id
             } = event
           ] = Enum.filter(published, &match?(%AgentRevokedByAdmin{}, &1))

    refute inspect(event) =~ created.token

    # twice is harmless and records nothing more
    assert :ok =
             RevokeNetworkApiKey.run(
               %{actor: ctx.admin, network: "acme", id: created.id},
               ctx.deps
             )

    assert [_] =
             Enum.filter(
               Tejente.EventBus.InMemory.published(),
               &match?(%AgentRevokedByAdmin{}, &1)
             )
  end

  test "AG2 an admin of another network cannot revoke a key of this one", ctx do
    created = key(ctx.owner, ctx.deps, "acme", "Claude laptop")

    assert {:error, {:not_found, _, _}} =
             RevokeNetworkApiKey.run(
               %{actor: ctx.admin, network: "globex", id: created.id},
               ctx.deps
             )

    assert {:ok, _} = FindActorByApiKey.run(%{token: created.token}, ctx.deps)

    assert {:error, {:forbidden, "accounts.api_key.manage_network"}} =
             RevokeNetworkApiKey.run(
               %{actor: Actor.user(ctx.owner.id, []), network: "acme", id: created.id},
               ctx.deps
             )

    assert {:ok, _} = FindActorByApiKey.run(%{token: created.token}, ctx.deps)
  end
end

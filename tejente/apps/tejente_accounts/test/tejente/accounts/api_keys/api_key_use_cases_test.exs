defmodule Tejente.Accounts.ApiKeys.Application.ApiKeyUseCasesTest do
  use ExUnit.Case, async: true

  alias Tejente.Accounts.ApiKeys.Application.{
    ApiKeyResponse,
    CreateApiKey,
    FindActorByApiKey,
    ListApiKeys,
    RevokeApiKey
  }

  alias Tejente.Accounts.Test.{Clock, Deps, Generators, Mothers}
  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, LogIn, RevokeRole}
  alias Tejente.AccountsContracts.{ApiKeyCreated, ApiKeyRevoked}
  alias Tejente.Shared.Actor

  setup do
    user = Mothers.registered_user(["operator"], Deps.users())
    {:ok, token} = LogIn.run(%{email: user.email, password: user.password}, Deps.users())
    {:ok, owner} = FindActorBySessionToken.run(%{token: token}, Deps.users())
    {:ok, deps: Deps.api_keys(), owner: owner}
  end

  defp create(owner, deps, attrs \\ []) do
    input = %{
      id: Generators.random_uuid(),
      name: "MCP agent",
      permissions: ["ops.outbox.manage"],
      network: "acme"
    }

    CreateApiKey.run(input |> Map.merge(Map.new(attrs)) |> Map.put(:actor, owner), deps)
  end

  test "AUTH5+AUTH7 a key resolves to an agent acting on behalf of its owner", %{
    deps: deps,
    owner: owner
  } do
    assert {:ok, %{id: id, token: "ak_" <> _ = token}} = create(owner, deps)

    assert {:ok,
            %Actor{
              kind: :agent,
              id: ^id,
              on_behalf_of: owner_id,
              network: "acme",
              permissions: perms
            }} =
             FindActorByApiKey.run(%{token: token}, deps)

    assert owner_id == owner.id
    assert MapSet.to_list(perms) == ["ops.outbox.manage"]

    assert [
             %ApiKeyCreated{
               api_key_id: ^id,
               permissions: ["ops.outbox.manage"],
               network_id: "acme"
             }
           ] =
             Enum.filter(Tejente.EventBus.InMemory.published(), &match?(%ApiKeyCreated{}, &1))

    assert {:ok, [%ApiKeyResponse{id: ^id, network_id: "acme", last_used_at: %DateTime{}}]} =
             ListApiKeys.run(%{actor: owner, network: "acme"}, deps)
  end

  test "AUTH5 cannot grant what the owner does not hold; agents cannot mint keys", %{
    deps: deps,
    owner: owner
  } do
    assert {:error, {:permissions_not_held, ["accounts.user.manage_roles"]}} =
             create(owner, deps, permissions: ["accounts.user.manage_roles"])

    assert {:error, {:permissions_not_held, []}} = create(owner, deps, permissions: [])

    agent = Actor.agent(Generators.random_uuid(), owner.id, ["ops.outbox.manage"])
    assert {:error, {:forbidden, _}} = create(agent, deps)
    assert {:error, {:forbidden, _}} = create(Actor.anonymous(), deps)
  end

  test "AUTH7 wrong secret, revoked and expired keys are invalid", %{deps: deps, owner: owner} do
    {:ok, %{id: id, token: token}} = create(owner, deps, expires_in_days: 1)

    assert {:error, :invalid_api_key} = FindActorByApiKey.run(%{token: token <> "x"}, deps)
    assert {:error, :invalid_api_key} = FindActorByApiKey.run(%{token: "Bearer nope"}, deps)

    Clock.advance(2, :day)
    assert {:error, :invalid_api_key} = FindActorByApiKey.run(%{token: token}, deps)

    {:ok, %{token: other}} = create(owner, deps)
    {:ok, _} = FindActorByApiKey.run(%{token: other}, deps)
    :ok = RevokeApiKey.run(%{id: id, actor: owner}, deps)

    assert [%ApiKeyRevoked{api_key_id: ^id}] =
             Enum.filter(Tejente.EventBus.InMemory.published(), &match?(%ApiKeyRevoked{}, &1))
  end

  test "AUTH6 only the owner (or revoke_any) revokes", %{deps: deps, owner: owner} do
    {:ok, %{id: id, token: token}} = create(owner, deps)
    stranger = Actor.user(Generators.random_uuid(), ["ops.outbox.manage"])

    assert {:error, {:not_owner, _, ^id}} = RevokeApiKey.run(%{id: id, actor: stranger}, deps)

    admin = Actor.user(Generators.random_uuid(), ["accounts.api_key.revoke_any"])
    assert :ok = RevokeApiKey.run(%{id: id, actor: admin}, deps)
    assert :ok = RevokeApiKey.run(%{id: id, actor: owner}, deps)
    assert {:error, :invalid_api_key} = FindActorByApiKey.run(%{token: token}, deps)
  end

  test "AUTH7 the key is capped by the owner's current roles", %{deps: deps, owner: owner} do
    {:ok, %{token: token}} = create(owner, deps)

    :ok =
      RevokeRole.run(
        %{user_id: owner.id, role: "operator", actor: Actor.system()},
        Deps.users()
      )

    assert {:ok, %Actor{permissions: perms}} = FindActorByApiKey.run(%{token: token}, deps)
    assert MapSet.size(perms) == 0
  end

  test "SS14 an admin of the key's network adds the governing permission with no role", %{
    deps: deps,
    owner: owner
  } do
    govern = "knowledge.skill.govern"
    custom = [permissions: [govern]]

    assert {:error, {:permissions_not_held, [^govern]}} = create(owner, deps, custom)

    assert {:error, {:permissions_not_held, [^govern]}} =
             create(owner, deps, custom ++ [admin_of: "other"])

    assert {:ok, %{token: token}} = create(owner, deps, custom ++ [admin_of: "acme"])
    assert {:ok, %Actor{permissions: held}} = FindActorByApiKey.run(%{token: token}, deps)
    assert MapSet.to_list(held) == [govern]

    # nothing else comes with it
    assert {:error, {:permissions_not_held, ["knowledge.entity.trust"]}} =
             create(owner, deps,
               permissions: ["knowledge.entity.trust"],
               admin_of: "acme",
               name: "trust"
             )

    assert {:ok, %{token: full}} = create(owner, deps, full: true, admin_of: "acme", name: "full")
    assert {:ok, %Actor{permissions: all}} = FindActorByApiKey.run(%{token: full}, deps)
    refute govern in all
  end
end

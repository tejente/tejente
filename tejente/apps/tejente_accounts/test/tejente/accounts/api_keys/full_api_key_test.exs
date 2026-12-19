defmodule Tejente.Accounts.ApiKeys.Application.FullApiKeyTest do
  # not async: swaps the global `config :tejente_accounts, Tejente.Accounts.Authorization`
  use ExUnit.Case, async: false

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, FindActorByApiKey}
  alias Tejente.Accounts.Test.{Deps, Generators, Mothers}
  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, LogIn, RevokeRole}
  alias Tejente.Shared.Actor

  @roles %{
    "reviewer" =>
      ~w(knowledge.claim.read knowledge.claim.decide ops.outbox.manage accounts.user.find networks.network.create knowledge.ai_cost.manage),
    "admin" => :all
  }

  setup do
    previous = Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization)

    Application.put_env(
      :tejente_accounts,
      Tejente.Accounts.Authorization,
      Keyword.merge(previous, roles: @roles, implicit_permissions: ~w(knowledge.claim.explore))
    )

    on_exit(fn ->
      Application.put_env(:tejente_accounts, Tejente.Accounts.Authorization, previous)
    end)

    :ok
  end

  defp owner(roles) do
    user = Mothers.registered_user(roles, Deps.users())
    {:ok, token} = LogIn.run(%{email: user.email, password: user.password}, Deps.users())
    {:ok, actor} = FindActorBySessionToken.run(%{token: token}, Deps.users())
    actor
  end

  defp create_full(owner) do
    CreateApiKey.run(
      %{
        id: Generators.random_uuid(),
        name: "full agent",
        full: true,
        network: "acme",
        actor: owner
      },
      Deps.api_keys()
    )
  end

  defp perms(token) do
    {:ok, %Actor{permissions: perms}} = FindActorByApiKey.run(%{token: token}, Deps.api_keys())
    perms |> MapSet.to_list() |> Enum.sort()
  end

  test "AK1 a full key needs no permission list and gets the owner's current permissions" do
    owner = owner(["reviewer"])
    assert {:ok, %{token: token}} = create_full(owner)

    assert perms(token) == ~w(knowledge.claim.decide knowledge.claim.explore knowledge.claim.read)
  end

  test "AK1 a full key loses what the owner loses, on the next call" do
    owner = owner(["reviewer"])
    {:ok, %{token: token}} = create_full(owner)
    assert "knowledge.claim.decide" in perms(token)

    :ok =
      RevokeRole.run(%{user_id: owner.id, role: "reviewer", actor: Actor.system()}, Deps.users())

    assert perms(token) == ["knowledge.claim.explore"]
  end

  test "AK1 a full key never carries internal, ops, instance or account administration permissions" do
    reviewer = owner(["reviewer"])
    {:ok, %{token: token}} = create_full(reviewer)
    held = perms(token)

    for forbidden <-
          ~w(ops.outbox.manage accounts.user.find networks.network.create knowledge.ai_cost.manage) do
      refute forbidden in held
    end

    admin = owner(["admin"])
    {:ok, %{token: admin_token}} = create_full(admin)
    admin_held = perms(admin_token)

    assert "knowledge.claim.decide" in admin_held
    internal = Tejente.Accounts.Users.Application.Roles.internal_permissions()
    assert Enum.filter(admin_held, &(&1 in internal)) == []

    for forbidden <-
          ~w(ops.outbox.manage accounts.api_key.revoke_any accounts.user.manage_roles networks.network.delete networks.membership.add knowledge.ai_cost.read knowledge.ai_cost.manage) do
      refute forbidden in admin_held
    end
  end

  test "AK1 a key that is not full still needs a permission list" do
    owner = owner(["reviewer"])

    assert {:error, {:permissions_not_held, []}} =
             CreateApiKey.run(
               %{id: Generators.random_uuid(), name: "x", network: "acme", actor: owner},
               Deps.api_keys()
             )
  end

  test "AK1 editing a full key cannot give it a list" do
    owner = owner(["reviewer"])
    {:ok, %{id: id, token: token}} = create_full(owner)

    assert :ok =
             Tejente.Accounts.ApiKeys.Application.UpdateApiKey.run(
               %{id: id, actor: owner, permissions: ["knowledge.claim.read"], name: "renamed"},
               Deps.api_keys()
             )

    assert perms(token) == ~w(knowledge.claim.decide knowledge.claim.explore knowledge.claim.read)
  end
end

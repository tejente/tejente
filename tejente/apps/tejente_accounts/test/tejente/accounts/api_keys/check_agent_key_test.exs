defmodule Tejente.Accounts.ApiKeys.Application.CheckAgentKeyTest do
  # MC18: a listen token stops working when the key behind it does.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.ApiKeys.Application.{CheckAgentKey, CreateApiKey, RevokeApiKey}
  alias Tejente.Accounts.Test.{Clock, Deps, Generators, Mothers}
  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, LogIn, RevokeRole}
  alias Tejente.Shared.Actor

  setup do
    user = Mothers.registered_user(["operator"], Deps.users())
    {:ok, token} = LogIn.run(%{email: user.email, password: user.password}, Deps.users())
    {:ok, owner} = FindActorBySessionToken.run(%{token: token}, Deps.users())
    deps = Deps.api_keys()

    {:ok, %{id: id}} =
      CreateApiKey.run(
        %{
          id: Generators.random_uuid(),
          name: "MCP agent",
          permissions: ["ops.outbox.manage"],
          network: "acme",
          expires_in_days: 1,
          actor: owner
        },
        deps
      )

    {:ok, deps: deps, owner: owner, id: id}
  end

  defp check(ctx, overrides \\ %{}) do
    %{actor: Actor.system(), key_id: ctx.id, owner_id: ctx.owner.id, network: "acme"}
    |> Map.merge(overrides)
    |> CheckAgentKey.run(ctx.deps)
  end

  test "MC18 a live key is the agent actor it was", ctx do
    id = ctx.id
    owner_id = ctx.owner.id

    assert {:ok, %Actor{kind: :agent, id: ^id, on_behalf_of: ^owner_id, network: "acme"} = actor} =
             check(ctx)

    assert MapSet.to_list(actor.permissions) == ["ops.outbox.manage"]
    assert actor.label == "MCP agent"
  end

  test "MC18 what the owner loses the key loses", ctx do
    :ok =
      RevokeRole.run(
        %{user_id: ctx.owner.id, role: "operator", actor: Actor.system()},
        Deps.users()
      )

    assert {:ok, actor} = check(ctx)
    assert MapSet.to_list(actor.permissions) == []
  end

  test "MC18 a revoked, expired, unknown or foreign key is invalid", ctx do
    for wrong <- [
          %{key_id: Generators.random_uuid()},
          %{key_id: "nope"},
          %{key_id: nil},
          %{owner_id: Generators.random_uuid()},
          %{network: "globex"}
        ] do
      assert {:error, :invalid_api_key} = check(ctx, wrong), inspect(wrong)
    end

    Clock.advance(2, :day)
    assert {:error, :invalid_api_key} = check(ctx)
    Clock.advance(-2, :day)

    :ok = RevokeApiKey.run(%{id: ctx.id, actor: ctx.owner}, ctx.deps)
    assert {:error, :invalid_api_key} = check(ctx)
  end

  test "MC18 only the system asks", ctx do
    assert {:error, {:forbidden, _}} = check(ctx, %{actor: ctx.owner})
  end
end

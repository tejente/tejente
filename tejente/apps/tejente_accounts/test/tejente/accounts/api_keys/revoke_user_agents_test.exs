defmodule Tejente.Accounts.ApiKeys.RevokeUserApiKeysTest do
  # AUTH15: a reset can also disconnect the agents of the person.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, FindActorByApiKey, RevokeUserApiKeys}
  alias Tejente.Accounts.Test.{Deps, Generators, Mothers}
  alias Tejente.Shared.Actor

  setup do
    users = Deps.users()
    deps = Deps.api_keys()
    {:ok, users: users, deps: deps}
  end

  defp key(owner, deps, name) do
    {:ok, %{token: token}} =
      CreateApiKey.run(
        %{
          id: Generators.random_uuid(),
          name: name,
          permissions: ["ops.outbox.manage"],
          network: "acme",
          actor: Actor.user(owner.id, ["ops.outbox.manage"])
        },
        deps
      )

    token
  end

  test "AUTH15 revokes every key of the person and none of anybody else's", ctx do
    mine = Mothers.registered_user([], ctx.users)
    theirs = Mothers.registered_user([], ctx.users)
    a = key(mine, ctx.deps, "Claude laptop")
    b = key(mine, ctx.deps, "Informe")
    c = key(theirs, ctx.deps, "Otro")

    assert {:ok, 2} =
             RevokeUserApiKeys.run(
               %{
                 actor: Actor.user(Generators.random_uuid(), ["accounts.user.reset_password"]),
                 user_id: mine.id
               },
               ctx.deps
             )

    assert {:error, _} = FindActorByApiKey.run(%{token: a}, ctx.deps)
    assert {:error, _} = FindActorByApiKey.run(%{token: b}, ctx.deps)
    assert {:ok, _} = FindActorByApiKey.run(%{token: c}, ctx.deps)
  end

  test "AUTH15 needs one of the reset permissions", ctx do
    mine = Mothers.registered_user([], ctx.users)

    assert {:error, {:forbidden, "accounts.user.reset_password"}} =
             RevokeUserApiKeys.run(
               %{actor: Actor.user(Generators.random_uuid(), []), user_id: mine.id},
               ctx.deps
             )

    # AUTH22: the permission that reset anybody is gone and opens nothing
    assert {:error, {:forbidden, "accounts.user.reset_password"}} =
             RevokeUserApiKeys.run(
               %{
                 actor:
                   Actor.user(Generators.random_uuid(), ["accounts.user.reset_password_any"]),
                 user_id: mine.id
               },
               ctx.deps
             )
  end
end

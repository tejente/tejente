defmodule Tejente.Accounts.Users.LastLoginTest do
  # AH4: the last access of an account to the instance, read only by the system for the admin screens.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, Mothers}

  alias Tejente.Accounts.Users.Application.{
    ChangeTemporaryPassword,
    CreateTemporaryUser,
    FindLoginInfo,
    LogIn
  }

  alias Tejente.Shared.Actor

  setup do
    deps = Deps.users()
    {:ok, deps: deps, user: Mothers.registered_user([], deps)}
  end

  defp info(deps, user, actor \\ Actor.system()),
    do: FindLoginInfo.run(%{actor: actor, user_ids: [user.id]}, deps)

  test "AH4 a new account has never signed in", %{deps: deps, user: user} do
    assert {:ok, by_user} = info(deps, user)
    assert by_user[user.id].last_login_at == nil
  end

  test "AH4 signing in records the instant, each sign-in moves it", %{deps: deps, user: user} do
    {:ok, _} = LogIn.run(%{email: user.email, password: user.password}, deps)
    first = Clock.utc_now()
    assert {:ok, %{} = by_user} = info(deps, user)
    assert by_user[user.id].last_login_at == first

    Clock.advance(3600, :second)
    {:ok, _} = LogIn.run(%{email: user.email, password: user.password}, deps)
    assert {:ok, by_user} = info(deps, user)
    assert by_user[user.id].last_login_at == Clock.utc_now()
  end

  test "AH4 a wrong password does not record an access", %{deps: deps, user: user} do
    assert {:error, :invalid_credentials} =
             LogIn.run(%{email: user.email, password: "not the password at all"}, deps)

    assert {:ok, by_user} = info(deps, user)
    assert by_user[user.id].last_login_at == nil
  end

  test "AH4 the forced change of a temporary password is not an access until the new one opens a session",
       %{deps: deps} do
    admin =
      Actor.user(Tejente.Accounts.Test.Generators.random_uuid(), [
        "accounts.user.create_temporary"
      ])

    id = Tejente.Accounts.Test.Generators.random_uuid()

    {:ok, %{temporary_password: pw}} =
      CreateTemporaryUser.run(%{actor: admin, id: id, email: "temp@example.com"}, deps)

    {:password_change_required, token} =
      LogIn.run(%{email: "temp@example.com", password: pw}, deps)

    assert {:ok, by_user} = FindLoginInfo.run(%{actor: Actor.system(), user_ids: [id]}, deps)
    assert by_user[id].last_login_at == nil

    {:ok, _} =
      ChangeTemporaryPassword.run(%{token: token, new_password: "a brand new password"}, deps)

    assert {:ok, by_user} = FindLoginInfo.run(%{actor: Actor.system(), user_ids: [id]}, deps)
    assert by_user[id].last_login_at == Clock.utc_now()
  end

  test "AH4 only the system reads it: a user or an API key is refused", %{deps: deps, user: user} do
    assert {:error, {:forbidden, _}} = info(deps, user, Actor.user(user.id, []))
  end
end

defmodule Tejente.Accounts.Users.LoginThrottleTest do
  # AUTH18: 8 wrong passwords for one e-mail in 10 minutes close the door for a while, for every password.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, Generators, Mothers}
  alias Tejente.Accounts.Users.Application.{CreateTemporaryUser, LogIn}
  alias Tejente.Shared.Actor

  setup do
    {:ok, deps: Deps.users(), user: Mothers.registered_user([], Deps.users())}
  end

  defp wrong(user, deps, n \\ 1) do
    for _ <- 1..n do
      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: user.email, password: "not the password!!"}, deps)
    end
  end

  defp right(user, deps), do: LogIn.run(%{email: user.email, password: user.password}, deps)

  test "AUTH18 eight wrong passwords close the door, even for the right one, and say how long",
       ctx do
    # the user of this test was registered with the default deps: register again in these
    user = Mothers.registered_user([], ctx.deps)
    wrong(user, ctx.deps, 8)

    assert {:error, {:too_many_attempts, seconds}} = right(user, ctx.deps)
    assert seconds in 1..600
  end

  test "AUTH18 seven wrong passwords still let the right one in", ctx do
    user = Mothers.registered_user([], ctx.deps)
    wrong(user, ctx.deps, 7)
    assert {:ok, _} = right(user, ctx.deps)
  end

  test "AUTH18 the answer is the same whether the account exists or not", ctx do
    email = "nobody-#{Generators.random_uuid()}@example.com"

    for _ <- 1..8,
        do:
          assert(
            {:error, :invalid_credentials} =
              LogIn.run(%{email: email, password: "not the password!!"}, ctx.deps)
          )

    assert {:error, {:too_many_attempts, _}} =
             LogIn.run(%{email: email, password: "not the password!!"}, ctx.deps)
  end

  test "AUTH18 the count is of one e-mail, ignoring case and spaces; another e-mail is untouched",
       ctx do
    user = Mothers.registered_user([], ctx.deps)
    other = Mothers.registered_user([], ctx.deps)
    wrong(user, ctx.deps, 8)

    assert {:error, {:too_many_attempts, _}} =
             LogIn.run(
               %{email: "  " <> String.upcase(user.email), password: user.password},
               ctx.deps
             )

    assert {:ok, _} = right(other, ctx.deps)
  end

  test "AUTH18 the door opens by itself after ten minutes", ctx do
    user = Mothers.registered_user([], ctx.deps)
    wrong(user, ctx.deps, 8)
    assert {:error, {:too_many_attempts, _}} = right(user, ctx.deps)

    Clock.advance(601, :second)
    assert {:ok, _} = right(user, ctx.deps)
  end

  test "AUTH18 wrong passwords older than ten minutes do not count", ctx do
    user = Mothers.registered_user([], ctx.deps)
    wrong(user, ctx.deps, 5)
    Clock.advance(601, :second)
    wrong(user, ctx.deps, 5)
    assert {:ok, _} = right(user, ctx.deps)
  end

  test "AUTH18 a success clears the count", ctx do
    user = Mothers.registered_user([], ctx.deps)
    wrong(user, ctx.deps, 7)
    assert {:ok, _} = right(user, ctx.deps)
    wrong(user, ctx.deps, 7)
    assert {:ok, _} = right(user, ctx.deps)
  end

  test "AUTH18 a refused attempt does not extend the wait", ctx do
    user = Mothers.registered_user([], ctx.deps)
    wrong(user, ctx.deps, 8)
    {:error, {:too_many_attempts, first}} = right(user, ctx.deps)

    for _ <- 1..20, do: right(user, ctx.deps)
    Clock.advance(100, :second)
    assert {:error, {:too_many_attempts, later}} = right(user, ctx.deps)
    assert later < first
  end

  test "AUTH18 a refused attempt does not even check the password", ctx do
    user = Mothers.registered_user([], ctx.deps)
    deps = Map.put(ctx.deps, :password_hasher, Tejente.Accounts.Test.SpyHasher)
    wrong(user, deps, 8)
    flush()

    assert {:error, {:too_many_attempts, _}} = right(user, deps)
    refute_received :hashed_or_verified
  end

  test "AUTH18 it applies to a temporary password too", ctx do
    {:ok, %{temporary_password: pw}} =
      CreateTemporaryUser.run(
        %{
          actor: Actor.user(Generators.random_uuid(), ["accounts.user.create_temporary"]),
          id: Generators.random_uuid(),
          email: "temp@example.com"
        },
        ctx.deps
      )

    for _ <- 1..8,
        do: LogIn.run(%{email: "temp@example.com", password: "not the password!!"}, ctx.deps)

    assert {:error, {:too_many_attempts, _}} =
             LogIn.run(%{email: "temp@example.com", password: pw}, ctx.deps)
  end

  defp flush do
    receive do
      :hashed_or_verified -> flush()
    after
      0 -> :ok
    end
  end
end

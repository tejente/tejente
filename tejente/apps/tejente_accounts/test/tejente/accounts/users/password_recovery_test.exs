defmodule Tejente.Accounts.Users.PasswordRecoveryTest do
  # PWR2..PWR6: recovering a forgotten password with a link sent by e-mail.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, InMemorySessionTokenRepository, Mothers}

  alias Tejente.Accounts.Users.Application.{
    CheckPasswordRecovery,
    FindActorBySessionToken,
    LogIn,
    RecoverPassword,
    RequestPasswordRecovery
  }

  alias Tejente.Accounts.Users.Domain.SessionToken
  alias Tejente.AccountsContracts.PasswordRecovered
  alias Tejente.Shared.Actor

  @new "my own long passphrase"

  setup do
    user = Mothers.registered_user([], Deps.users())
    {:ok, deps: Deps.users(), user: user}
  end

  defp request(deps, email, ip \\ "203.0.113.7"),
    do: RequestPasswordRecovery.run(%{email: email, ip: ip}, deps)

  defp token(deps, user) do
    {:ok, %{delivery: %{token: token}}} = request(deps, user.email)
    token
  end

  defp events, do: Tejente.EventBus.InMemory.published()

  describe "RequestPasswordRecovery" do
    test "PWR2 an e-mail with an account gets a token that lives one hour", ctx do
      assert {:ok, %{delivery: %{to: to, token: token, expires_at: expires_at}}} =
               request(ctx.deps, ctx.user.email)

      assert to == ctx.user.email
      assert DateTime.diff(expires_at, Clock.utc_now(), :minute) == 60
      assert :ok = CheckPasswordRecovery.run(%{token: token}, ctx.deps)
    end

    test "PWR2 the e-mail is matched ignoring case and spaces", ctx do
      assert {:ok, %{delivery: %{to: to}}} =
               request(ctx.deps, "  " <> String.upcase(ctx.user.email) <> " ")

      assert to == ctx.user.email
    end

    test "PWR2 only the hash of the token is stored, in a context of its own", ctx do
      token = token(ctx.deps, ctx.user)

      assert [%SessionToken{context: "password_recovery", token_hash: hash}] =
               InMemorySessionTokenRepository.all()

      assert {:ok, ^hash} = SessionToken.hash(token)
      refute inspect(InMemorySessionTokenRepository.all()) =~ token
    end

    test "PWR2 an e-mail without account, an invalid one and an empty one answer the same, with no delivery",
         ctx do
      with_account = request(ctx.deps, ctx.user.email)
      assert {:ok, %{delivery: %{}}} = with_account

      for email <- ["nobody@example.com", "not an e-mail", "", nil] do
        assert {:ok, %{delivery: nil} = answer} = request(ctx.deps, email)
        assert Map.keys(answer) == Map.keys(elem(with_account, 1))
      end
    end

    test "PWR2 a newer link replaces the older one", ctx do
      first = token(ctx.deps, ctx.user)
      second = token(ctx.deps, ctx.user)

      assert {:error, :invalid_token} = CheckPasswordRecovery.run(%{token: first}, ctx.deps)
      assert :ok = CheckPasswordRecovery.run(%{token: second}, ctx.deps)
    end

    test "PWR2 asking creates no event", ctx do
      token = token(ctx.deps, ctx.user)
      refute Enum.any?(events(), &match?(%PasswordRecovered{}, &1))
      refute inspect(events()) =~ token
    end

    test "PWR3 the fourth request for one e-mail in an hour sends nothing, with the same answer",
         ctx do
      for n <- 1..3 do
        assert {:ok, %{delivery: %{}}} = request(ctx.deps, ctx.user.email, "198.51.100.#{n}")
      end

      assert {:ok, %{delivery: nil} = answer} = request(ctx.deps, ctx.user.email, "198.51.100.9")
      assert Map.keys(answer) == [:delivery]
    end

    test "PWR3 an hour later the e-mail may ask again", ctx do
      for n <- 1..3, do: request(ctx.deps, ctx.user.email, "198.51.100.#{n}")
      assert {:ok, %{delivery: nil}} = request(ctx.deps, ctx.user.email)

      Clock.advance(3601, :second)
      assert {:ok, %{delivery: %{}}} = request(ctx.deps, ctx.user.email)
    end

    test "PWR3 the eleventh request from one IP sends nothing, whatever the e-mail", ctx do
      users = for _ <- 1..11, do: Mothers.registered_user([], ctx.deps)

      {first_ten, [eleventh]} = Enum.split(users, 10)

      for user <- first_ten do
        assert {:ok, %{delivery: %{}}} = request(ctx.deps, user.email, "192.0.2.1")
      end

      assert {:ok, %{delivery: nil}} = request(ctx.deps, eleventh.email, "192.0.2.1")
      assert {:ok, %{delivery: %{}}} = request(ctx.deps, eleventh.email, "192.0.2.2")
    end

    test "PWR3 requests for addresses without account count too, so the limit tells nothing",
         ctx do
      for _ <- 1..3, do: request(ctx.deps, "ghost@example.com")
      assert {:ok, %{delivery: nil}} = request(ctx.deps, "ghost@example.com")
    end
  end

  describe "CheckPasswordRecovery" do
    test "PWR4 an invented, malformed or missing token is invalid", ctx do
      invented = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      for bad <- [invented, "short", "", nil, 42] do
        assert {:error, :invalid_token} = CheckPasswordRecovery.run(%{token: bad}, ctx.deps)
      end
    end

    test "PWR4 the link expires after an hour", ctx do
      token = token(ctx.deps, ctx.user)
      Clock.advance(59 * 60, :second)
      assert :ok = CheckPasswordRecovery.run(%{token: token}, ctx.deps)
      Clock.advance(2 * 60, :second)
      assert {:error, :invalid_token} = CheckPasswordRecovery.run(%{token: token}, ctx.deps)
    end

    test "PWR4 a session token is not a recovery link", ctx do
      {:ok, session} = LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
      assert {:error, :invalid_token} = CheckPasswordRecovery.run(%{token: session}, ctx.deps)
    end
  end

  describe "RecoverPassword" do
    test "PWR5 replaces the password, closes every session and enters with a new one", ctx do
      {:ok, old_session} =
        LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)

      token = token(ctx.deps, ctx.user)

      assert {:ok, session} =
               RecoverPassword.run(%{token: token, new_password: @new}, ctx.deps)

      assert {:ok, %Actor{kind: :user, id: id}} =
               FindActorBySessionToken.run(%{token: session}, ctx.deps)

      assert id == ctx.user.id

      assert {:error, :invalid_token} =
               FindActorBySessionToken.run(%{token: old_session}, ctx.deps)

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)

      assert {:ok, _} = LogIn.run(%{email: ctx.user.email, password: @new}, ctx.deps)
    end

    test "PWR5 the link works once", ctx do
      token = token(ctx.deps, ctx.user)
      assert {:ok, _} = RecoverPassword.run(%{token: token, new_password: @new}, ctx.deps)

      assert {:error, :invalid_token} =
               RecoverPassword.run(%{token: token, new_password: "another long phrase"}, ctx.deps)

      assert {:error, :invalid_token} = CheckPasswordRecovery.run(%{token: token}, ctx.deps)
    end

    test "PWR4 an expired or invented link recovers nothing", ctx do
      token = token(ctx.deps, ctx.user)
      Clock.advance(3601, :second)

      assert {:error, :invalid_token} =
               RecoverPassword.run(%{token: token, new_password: @new}, ctx.deps)

      invented = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      assert {:error, :invalid_token} =
               RecoverPassword.run(%{token: invented, new_password: @new}, ctx.deps)

      assert {:ok, _} = LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
    end

    test "PWR4 a password out of 12 to 72 bytes is refused and the link stays good", ctx do
      token = token(ctx.deps, ctx.user)

      assert {:error, {:invalid, Tejente.Accounts.Users.Domain.Password, :password_length}} =
               RecoverPassword.run(%{token: token, new_password: "short"}, ctx.deps)

      assert {:error, {:invalid, Tejente.Accounts.Users.Domain.Password, :password_length}} =
               RecoverPassword.run(
                 %{token: token, new_password: String.duplicate("a", 73)},
                 ctx.deps
               )

      assert :ok = CheckPasswordRecovery.run(%{token: token}, ctx.deps)
    end

    test "PWR4 the temporary password in force cannot be the new one", ctx do
      alias Tejente.Accounts.Users.Application.CreateTemporaryUser

      admin =
        Actor.user(Tejente.Accounts.Test.Generators.random_uuid(), [
          "accounts.user.create_temporary"
        ])

      email = Mothers.email()

      {:ok, %{temporary_password: temporary}} =
        CreateTemporaryUser.run(
          %{actor: admin, id: Tejente.Accounts.Test.Generators.random_uuid(), email: email},
          ctx.deps
        )

      {:ok, %{delivery: %{token: token}}} = request(ctx.deps, email)

      assert {:error, :same_password} =
               RecoverPassword.run(%{token: token, new_password: temporary}, ctx.deps)

      assert {:ok, _} = RecoverPassword.run(%{token: token, new_password: @new}, ctx.deps)
      assert {:ok, _} = LogIn.run(%{email: email, password: @new}, ctx.deps)
    end

    test "PWR5 records the event with the user id only, never the token or the password", ctx do
      token = token(ctx.deps, ctx.user)
      {:ok, _} = RecoverPassword.run(%{token: token, new_password: @new}, ctx.deps)

      assert [%PasswordRecovered{user_id: id}] =
               Enum.filter(events(), &match?(%PasswordRecovered{}, &1))

      assert id == ctx.user.id
      refute inspect(events()) =~ token
      refute inspect(events()) =~ @new
    end

    test "PWR6 recovering never clears the count of wrong passwords", ctx do
      key = Tejente.Accounts.Users.Application.LoginPolicy.key(ctx.user.email)
      :ok = ctx.deps.login_throttle.record_failure(key, Clock.utc_now())
      token = token(ctx.deps, ctx.user)
      {:ok, _} = RecoverPassword.run(%{token: token, new_password: @new}, ctx.deps)

      assert [_] =
               ctx.deps.login_throttle.recent_failures(key, DateTime.add(Clock.utc_now(), -600))
    end
  end
end

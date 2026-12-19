defmodule Tejente.Accounts.Users.LoginCodeTest do
  # CL2..CL7: signing in with a six-digit code sent by e-mail.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{
    Clock,
    Deps,
    InMemoryLoginCodeRepository,
    InMemorySessionTokenRepository,
    Mothers
  }

  alias Tejente.Accounts.Users.Application.{
    ChangeTemporaryPassword,
    CreateTemporaryUser,
    FindActorBySessionToken,
    ListSessions,
    LogIn,
    LoginPolicy,
    RequestLoginCode,
    VerifyLoginCode
  }

  alias Tejente.AccountsContracts.CodeLogin
  alias Tejente.Shared.Actor

  setup do
    user = Mothers.registered_user([], Deps.users())
    {:ok, deps: Deps.users(), user: user}
  end

  defp request(deps, email, ip \\ "203.0.113.7"),
    do: RequestLoginCode.run(%{email: email, ip: ip}, deps)

  # asks for a code and returns what the person would have: the request and the code from the mail
  defp issue(deps, user) do
    {:ok, %{request_id: id, delivery: %{code: code}}} = request(deps, user.email)
    {id, code}
  end

  defp verify(deps, user, id, code, extra \\ %{}),
    do:
      VerifyLoginCode.run(
        Map.merge(%{email: user.email, request_id: id, code: code}, extra),
        deps
      )

  defp wrong(code), do: if(code == "000000", do: "000001", else: "000000")

  defp events, do: Tejente.EventBus.InMemory.published()

  describe "RequestLoginCode" do
    test "CL2 an e-mail with an account gets a six-digit code that lives ten minutes", ctx do
      assert {:ok, %{request_id: id, delivery: %{to: to, code: code, expires_at: expires_at}}} =
               request(ctx.deps, ctx.user.email)

      assert to == ctx.user.email
      assert code =~ ~r/^\d{6}$/
      assert {:ok, _} = Ecto.UUID.cast(id)
      assert DateTime.diff(expires_at, Clock.utc_now(), :minute) == 10
    end

    test "CL2 the e-mail is matched ignoring case and spaces", ctx do
      assert {:ok, %{delivery: %{to: to}}} =
               request(ctx.deps, "  " <> String.upcase(ctx.user.email) <> " ")

      assert to == ctx.user.email
    end

    test "CL2 no account, an invalid e-mail and an empty one answer the same, with no delivery",
         ctx do
      {:ok, with_account} = request(ctx.deps, ctx.user.email)

      for email <- ["nobody@example.com", "not an e-mail", "", nil] do
        assert {:ok, %{delivery: nil, request_id: id} = answer} = request(ctx.deps, email)
        assert Map.keys(answer) == Map.keys(with_account)
        assert {:ok, _} = Ecto.UUID.cast(id)
      end
    end

    test "CL2 the fourth request for an e-mail in an hour sends nothing, with the same answer",
         ctx do
      {:ok, first} = request(ctx.deps, ctx.user.email, "198.51.100.1")
      assert first.delivery

      for n <- 2..3,
          do:
            assert({:ok, %{delivery: %{}}} = request(ctx.deps, ctx.user.email, "198.51.100.#{n}"))

      assert {:ok, %{delivery: nil} = answer} = request(ctx.deps, ctx.user.email, "198.51.100.9")
      assert Map.keys(answer) == Map.keys(first)

      Clock.advance(3601, :second)
      assert {:ok, %{delivery: %{}}} = request(ctx.deps, ctx.user.email)
    end

    test "CL2 the eleventh request from one IP sends nothing, whatever the e-mail", ctx do
      users = for _ <- 1..11, do: Mothers.registered_user([], ctx.deps)
      {first_ten, [eleventh]} = Enum.split(users, 10)

      for user <- first_ten,
          do: assert({:ok, %{delivery: %{}}} = request(ctx.deps, user.email, "192.0.2.1"))

      assert {:ok, %{delivery: nil}} = request(ctx.deps, eleventh.email, "192.0.2.1")
      assert {:ok, %{delivery: %{}}} = request(ctx.deps, eleventh.email, "192.0.2.2")
    end

    test "CL2 requests for addresses without account count too, so the limit tells nothing",
         ctx do
      for _ <- 1..3, do: request(ctx.deps, "ghost@example.com")
      assert {:ok, %{delivery: nil}} = request(ctx.deps, "ghost@example.com")
    end

    test "CL2 asking never touches the count of wrong passwords of AUTH18", ctx do
      issue(ctx.deps, ctx.user)
      key = LoginPolicy.key(ctx.user.email)

      assert [] =
               ctx.deps.login_throttle.recent_failures(key, DateTime.add(Clock.utc_now(), -600))
    end

    test "CL3 only a salted hash of the code is stored, never the code, and every request leaves a row",
         ctx do
      {_id, code} = issue(ctx.deps, ctx.user)
      request(ctx.deps, "ghost@example.com")

      assert [_, _] = rows = InMemoryLoginCodeRepository.all()
      refute inspect(rows) =~ code
      assert Enum.all?(rows, &(is_binary(&1.salt) and byte_size(&1.code_hash) == 32))
      assert Enum.count(rows, &is_nil(&1.user_id)) == 1
      assert Enum.all?(rows, &(&1.ip_hash && &1.ip_hash != "203.0.113.7"))
    end

    test "CL3 asking creates no event and the code is in none", ctx do
      {_id, code} = issue(ctx.deps, ctx.user)
      refute Enum.any?(events(), &match?(%CodeLogin{}, &1))
      refute inspect(events()) =~ code
    end
  end

  describe "VerifyLoginCode" do
    test "CL5 the right code opens a normal session with the browser registered", ctx do
      {id, code} = issue(ctx.deps, ctx.user)

      assert {:ok, token} =
               verify(ctx.deps, ctx.user, id, code, %{user_agent: "Mozilla/5.0 Test"})

      assert {:ok, %Actor{kind: :user, id: user_id}} =
               FindActorBySessionToken.run(%{token: token}, ctx.deps)

      assert user_id == ctx.user.id

      assert {:ok, [%{user_agent: "Mozilla/5.0 Test", current: true}]} =
               ListSessions.run(
                 %{actor: Actor.user(ctx.user.id, []), session_token: token},
                 ctx.deps
               )
    end

    test "CL5 signing in by code leaves the password and the other sessions alone", ctx do
      {:ok, other} = LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
      {id, code} = issue(ctx.deps, ctx.user)
      assert {:ok, _} = verify(ctx.deps, ctx.user, id, code)

      assert {:ok, _} = FindActorBySessionToken.run(%{token: other}, ctx.deps)
      assert {:ok, _} = LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
    end

    test "CL5 records the event with the user id only, never the code", ctx do
      {id, code} = issue(ctx.deps, ctx.user)
      {:ok, token} = verify(ctx.deps, ctx.user, id, code)

      assert [%CodeLogin{user_id: user_id}] = Enum.filter(events(), &match?(%CodeLogin{}, &1))
      assert user_id == ctx.user.id
      refute inspect(events()) =~ code
      refute inspect(events()) =~ token
    end

    test "CL4 the code is typed ignoring spaces around it and the e-mail ignoring case", ctx do
      {id, code} = issue(ctx.deps, ctx.user)

      assert {:ok, _} =
               VerifyLoginCode.run(
                 %{
                   email: " " <> String.upcase(ctx.user.email),
                   request_id: id,
                   code: " #{code} "
                 },
                 ctx.deps
               )
    end

    test "CL4 a wrong, expired, used, exhausted, unknown or other-address code is the same error",
         ctx do
      other = Mothers.registered_user([], ctx.deps)

      {id, code} = issue(ctx.deps, ctx.user)
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, id, wrong(code))
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, id, "12345")
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, id, nil)
      assert {:error, :invalid_code} = verify(ctx.deps, other, id, code)

      # used
      assert {:ok, _} = verify(ctx.deps, ctx.user, id, code)
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, id, code)

      # unknown request, and one that is not even an id
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, Ecto.UUID.generate(), code)
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, "nope", code)

      # expired
      {id2, code2} = issue(ctx.deps, ctx.user)
      Clock.advance(601, :second)
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, id2, code2)

      # request of an address without account
      {:ok, %{request_id: ghost}} = request(ctx.deps, "ghost@example.com")
      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, ghost, "123456")
    end

    test "CL4 the code is good for ten minutes and not a second more", ctx do
      {id, code} = issue(ctx.deps, ctx.user)
      Clock.advance(599, :second)
      assert {:ok, _} = verify(ctx.deps, ctx.user, id, code)
    end

    test "CL4 the sixth try with the right code fails: every try takes an attempt first", ctx do
      {id, code} = issue(ctx.deps, ctx.user)

      for _ <- 1..5,
          do: assert({:error, :invalid_code} = verify(ctx.deps, ctx.user, id, wrong(code)))

      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, id, code)
      assert [%{attempts: 5, used_at: nil}] = InMemoryLoginCodeRepository.all()
    end

    test "CL4 four wrong tries and then the right one still enter (the fifth attempt)", ctx do
      {id, code} = issue(ctx.deps, ctx.user)
      for _ <- 1..4, do: verify(ctx.deps, ctx.user, id, wrong(code))
      assert {:ok, _} = verify(ctx.deps, ctx.user, id, code)
    end

    test "CL4 a newer code does not revive an exhausted one, and each has its own attempts",
         ctx do
      {id, code} = issue(ctx.deps, ctx.user)
      for _ <- 1..5, do: verify(ctx.deps, ctx.user, id, wrong(code))
      {id2, code2} = issue(ctx.deps, ctx.user)

      assert {:error, :invalid_code} = verify(ctx.deps, ctx.user, id, code)
      assert {:ok, _} = verify(ctx.deps, ctx.user, id2, code2)
    end

    test "CL4 the code of one person does not open the account of another", ctx do
      other = Mothers.registered_user([], ctx.deps)
      {id, code} = issue(ctx.deps, ctx.user)
      assert {:error, :invalid_code} = verify(ctx.deps, other, id, code)
    end

    test "CL4 the token of the session is in no stored row", ctx do
      {id, code} = issue(ctx.deps, ctx.user)
      {:ok, token} = verify(ctx.deps, ctx.user, id, code)
      refute inspect(InMemoryLoginCodeRepository.all()) =~ token
      refute inspect(InMemorySessionTokenRepository.all()) =~ token
    end
  end

  describe "temporary password" do
    setup ctx do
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

      {:ok, temp: %{email: email, password: temporary}}
    end

    test "CL6 the code enters through the restricted session and the temporary password stops working",
         ctx do
      {id, code} = issue(ctx.deps, ctx.temp)

      assert {:password_change_required, restricted} = verify(ctx.deps, ctx.temp, id, code)

      assert {:error, :invalid_token} =
               FindActorBySessionToken.run(%{token: restricted}, ctx.deps)

      assert {:ok, session} =
               ChangeTemporaryPassword.run(
                 %{token: restricted, new_password: "my own long passphrase"},
                 ctx.deps
               )

      assert {:ok, %Actor{kind: :user}} = FindActorBySessionToken.run(%{token: session}, ctx.deps)

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.temp.email, password: ctx.temp.password}, ctx.deps)

      assert {:ok, _} =
               LogIn.run(%{email: ctx.temp.email, password: "my own long passphrase"}, ctx.deps)
    end

    test "CL6 the temporary password cannot be chosen again", ctx do
      {id, code} = issue(ctx.deps, ctx.temp)
      {:password_change_required, restricted} = verify(ctx.deps, ctx.temp, id, code)

      assert {:error, :same_password} =
               ChangeTemporaryPassword.run(
                 %{token: restricted, new_password: ctx.temp.password},
                 ctx.deps
               )
    end

    test "CL6 a temporary password that already expired still has to be replaced", ctx do
      Clock.advance(8 * 24 * 3600, :second)
      {id, code} = issue(ctx.deps, ctx.temp)

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.temp.email, password: ctx.temp.password}, ctx.deps)

      assert {:password_change_required, _} = verify(ctx.deps, ctx.temp, id, code)
    end
  end

  describe "AUTH18 is shared" do
    test "CL7 eight wrong codes for an e-mail block the next try even with the right code", ctx do
      # 5 + 3 wrong codes (only the failures count, not the requests)
      {first, first_code} = issue(ctx.deps, ctx.user)

      for _ <- 1..5,
          do:
            assert({:error, :invalid_code} = verify(ctx.deps, ctx.user, first, wrong(first_code)))

      {second, second_code} = issue(ctx.deps, ctx.user)

      for _ <- 1..3,
          do:
            assert(
              {:error, :invalid_code} = verify(ctx.deps, ctx.user, second, wrong(second_code))
            )

      {:ok, %{request_id: id, delivery: %{code: code}}} =
        request(ctx.deps, ctx.user.email, "198.51.100.77")

      assert {:error, {:too_many_attempts, seconds}} = verify(ctx.deps, ctx.user, id, code)
      assert seconds > 0

      # the password door is closed by the same count
      assert {:error, {:too_many_attempts, _}} =
               LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
    end

    test "CL7 wrong passwords count against the code door too", ctx do
      for _ <- 1..8,
          do: LogIn.run(%{email: ctx.user.email, password: "wrong password here"}, ctx.deps)

      {id, code} = issue(ctx.deps, ctx.user)
      assert {:error, {:too_many_attempts, _}} = verify(ctx.deps, ctx.user, id, code)
    end

    test "CL7 an address without account is refused the same way, with the same wait", ctx do
      ghost = %{email: "ghost@example.com"}

      for _ <- 1..8, do: verify(ctx.deps, ghost, Ecto.UUID.generate(), "123456")

      assert {:error, {:too_many_attempts, _}} =
               verify(ctx.deps, ghost, Ecto.UUID.generate(), "123456")
    end

    test "CL7 a success clears the count of wrong passwords", ctx do
      for _ <- 1..3,
          do: LogIn.run(%{email: ctx.user.email, password: "wrong password here"}, ctx.deps)

      {id, code} = issue(ctx.deps, ctx.user)
      assert {:ok, _} = verify(ctx.deps, ctx.user, id, code)

      key = LoginPolicy.key(ctx.user.email)

      assert [] =
               ctx.deps.login_throttle.recent_failures(key, DateTime.add(Clock.utc_now(), -600))
    end
  end
end
